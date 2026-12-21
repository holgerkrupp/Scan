import AppKit
import CoreText
import Foundation
@preconcurrency import Vision

/// Steps of an export that take long enough to show, reported in order.
enum ExportProgress: Equatable {
    /// Vision reads page `page` of `of` for the document tokens of the filename.
    case readingText(page: Int, of: Int)
    /// Apple Intelligence proposes the document name and fields from that text.
    case proposingName
    /// Page `page` of `of` is written; `recognizingText` when a searchable
    /// PDF runs Vision on it.
    case writingPage(page: Int, of: Int, recognizingText: Bool)
}

/// What the document tokens of a filename are filled with.
struct DocumentNaming: Sendable {
    /// `{name}`; nil leaves it at `DocumentName.fallback`.
    var name: String?
    /// `{docdate}`, `{sender}`, `{type}`, `{subject}` and `{person}`.
    var metadata: DocumentMetadata?
}

final class ScanOutputWriter {
    /// Both input paths use the same grouping and naming rules. Stored pages
    /// are loaded on demand so the export never holds a whole feeder batch.
    private struct ExportPage {
        let side: PageSide
        let load: () throws -> PageFrame?

        init(side: PageSide, load: @escaping () throws -> PageFrame?) {
            self.side = side
            self.load = load
        }

        init(_ frame: PageFrame) {
            self.init(side: frame.side) { frame }
        }
    }

    /// Fills the `{name}` token of the filename template; nil leaves it at the fallback.
    private let nameSuggester: DocumentNameSuggesting?
    /// Fills the sender, type and subject; the date and person need no model.
    private let documentModel: DocumentModel
    /// Called on the main actor before each long step of `write(pages:)`.
    var onProgress: ((ExportProgress) -> Void)?

    init(nameSuggester: DocumentNameSuggesting? = FoundationModelNameSuggester(), documentModel: DocumentModel = AppleIntelligenceDocumentModel()) {
        self.nameSuggester = nameSuggester
        self.documentModel = documentModel
    }

    /// `people` is the list `{person}` is chosen from, one person per line.
    func write(frames: [PageFrame], options: ScanOptions, destinationFolder: URL, ocrLanguage: OCRLanguage = .german, people: String = "") async throws -> ScanJobResult {
        let processed = try frames.compactMap { try ScanImageProcessor.process($0, settings: options.processing, outputDPI: options.export.outputDPI) }
        return try await export(processed.map(ExportPage.init), options: options, destinationFolder: destinationFolder, ocrLanguage: ocrLanguage, people: people, date: Date(), naming: nil)
    }

    /// File-backed pages are read one at a time, so large feeder batches do not
    /// stay resident. This is the workspace's path: the pages are already
    /// processed renditions, so only the output resolution and compression are
    /// applied here and the export matches what the grid shows.
    /// A given `naming` skips reading the document for its name and reports no
    /// progress: the quick save before the export in the background uses it.
    func write(pages: [StoredPage], options: ScanOptions, destinationFolder: URL, ocrLanguage: OCRLanguage = .german, people: String = "", date: Date = Date(), naming: DocumentNaming? = nil) async throws -> ScanJobResult {
        let sources = pages.map { page in
            ExportPage(side: page.side) { try self.process(page, options: options) }
        }
        return try await export(sources, options: options, destinationFolder: destinationFolder, ocrLanguage: ocrLanguage, people: people, date: date, naming: naming)
    }

    private func export(_ pages: [ExportPage], options: ScanOptions, destinationFolder: URL, ocrLanguage: OCRLanguage, people: String, date: Date, naming: DocumentNaming?) async throws -> ScanJobResult {
        guard !pages.isEmpty else { throw ScannerError.outputFailed("No non-blank pages were received from the scanner.") }
        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        let onProgress = naming == nil ? self.onProgress : nil
        let settings = options.export
        var sharedNaming = naming
        if sharedNaming == nil && (settings.combinesPages || settings.filenameAnalysis == .batch) {
            sharedNaming = await documentNaming(for: settings, language: ocrLanguage, people: people, pages: pages)
        }
        if settings.combinesPages, let documentName = sharedNaming {
            let name = Self.renderName(settings, date: date, naming: documentName, page: nil, side: nil)
            let url = try uniqueURL(folder: destinationFolder, name: name, ext: settings.outputFormat.fileExtension)
            let count = try await writePDF(pages: pages, to: url, settings: settings, offset: 0, total: pages.count, progress: onProgress)
            return ScanJobResult(outputURLs: [url], pagesScanned: count, outputByteCount: fileSize(url))
        }

        let isPDF = settings.outputFormat == .pdf || settings.outputFormat == .searchablePDF
        let bySheet = isPDF && settings.exportMode == .separateSheets
        let groups = bySheet ? Self.sheets(pages, side: \.side) : pages.map { [$0] }
        var urls: [URL] = []
        var count = 0
        var bytes: Int64 = 0
        for group in groups {
            let frames = try group.compactMap { try $0.load() }
            guard let first = frames.first else { continue }
            let filePages = frames.map(ExportPage.init)
            let documentName: DocumentNaming
            if let sharedNaming {
                documentName = sharedNaming
            } else {
                documentName = await documentNaming(for: settings, language: ocrLanguage, people: people,
                                                    pages: filePages, offset: count, total: pages.count)
            }
            let name = Self.renderName(settings, date: date, naming: documentName, page: urls.count + 1, side: Self.sheetSide(frames))
            let url = try uniqueURL(folder: destinationFolder, name: name, ext: settings.outputFormat.fileExtension)
            if !isPDF {
                onProgress?(.writingPage(page: count + 1, of: pages.count, recognizingText: false))
            }
            switch settings.outputFormat {
            case .pdf, .searchablePDF:
                _ = try await writePDF(pages: filePages, to: url, settings: settings, offset: count, total: pages.count, progress: onProgress)
            case .jpeg: try encode(frame: first, to: url, type: .jpeg, quality: settings.jpegQuality)
            case .png: try encode(frame: first, to: url, type: .png, quality: 1)
            case .tiff: try encode(frame: first, to: url, type: .tiff, quality: 1)
            }
            count += frames.count
            bytes += fileSize(url)
            urls.append(url)
        }
        guard count > 0 else { throw ScannerError.outputFailed("No non-blank pages were received from the scanner.") }
        return ScanJobResult(outputURLs: urls, pagesScanned: count, outputByteCount: bytes)
    }

    /// Hard links the page files into a private folder, so a new scan or
    /// Clear cannot take them away from an export that is still running.
    static func snapshot(_ pages: [StoredPage]) throws -> (pages: [StoredPage], folder: URL) {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent("Scan-Export-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let copies = try pages.enumerated().map { index, page in
            let url = folder.appendingPathComponent("\(index)-\(page.fileURL.lastPathComponent)")
            do { try manager.linkItem(at: page.fileURL, to: url) } catch { try manager.copyItem(at: page.fileURL, to: url) }
            var copy = page
            copy.fileURL = url
            return copy
        }
        return (copies, folder)
    }

    /// Keep each successful move visible to the caller even if a later file fails.
    func replace(_ outputs: inout [URL], with finished: [URL], staging: URL, destination: URL) throws {
        guard finished.count == outputs.count else {
            throw ScannerError.outputFailed("The finished export has \(finished.count) files instead of \(outputs.count).")
        }
        let stagedFiles = Set(finished)
        for (index, file) in finished.enumerated() {
            let saved = outputs[index]
            guard try itemType(at: saved) == .typeRegular else {
                throw ScannerError.outputFailed(String(localized: "The saved scan is no longer available at \(saved.path)."))
            }
            let folder = file.deletingLastPathComponent()
            let components = folder.pathComponents.dropFirst(staging.pathComponents.count)
            var name = file.deletingPathExtension().lastPathComponent
            // Only undo staging's numbering when the original is in the same folder.
            if let match = name.wholeMatch(of: /(.+)-\d+/),
               stagedFiles.contains(folder.appending(component: "\(match.1).\(file.pathExtension)")) {
                name = String(match.1)
            }
            let relativeName = (components + [name]).joined(separator: "/")
            let target = try uniqueURL(folder: destination, name: relativeName, ext: file.pathExtension, replacing: saved)
            if target == saved {
                _ = try FileManager.default.replaceItemAt(saved, withItemAt: file)
            } else {
                try FileManager.default.moveItem(at: file, to: target)
                outputs[index] = target
                try FileManager.default.removeItem(at: saved)
            }
        }
    }

    /// The pages grouped by sheet: a front starts a sheet and the back right
    /// after it joins it. A side left alone (its other side was blank and
    /// removed, or the scan was single-sided) makes a sheet of its own.
    static func sheets<Page>(_ pages: [Page], side: (Page) -> PageSide) -> [[Page]] {
        var sheets: [[Page]] = []
        for page in pages {
            if side(page) == .back, let last = sheets.last, last.count == 1, side(last[0]) == .front {
                sheets[sheets.count - 1].append(page)
            } else {
                sheets.append([page])
            }
        }
        return sheets
    }

    /// `{side}` of a sheet's file: its side when it has only one, else nil ("all").
    private static func sheetSide(_ sheet: [PageFrame]) -> String? { sheet.count == 1 ? sheet[0].side.rawValue : nil }

    private func process(_ page: StoredPage, options: ScanOptions) throws -> PageFrame? {
        var frame = PageFrame(id: page.id, pageIndex: page.pageIndex, side: page.side, pixelFormat: page.pixelFormat, width: page.width, height: page.height, resolutionDPI: page.resolutionDPI, data: try Data(contentsOf: page.fileURL, options: .mappedIfSafe))
        frame.isLineart = page.isLineart
        return try ScanImageProcessor.process(frame, settings: ImageProcessingSettings(), outputDPI: options.export.outputDPI)
    }

    private func decode(_ frame: PageFrame, quality: Double = 1.0) throws -> CGImage {
        var data = frame.data
        if quality < 0.999, let source = NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            data = NSBitmapImageRep(cgImage: source).representation(using: .jpeg, properties: [.compressionFactor: quality]) ?? data
        }
        guard let image = NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw ScannerError.outputFailed("Could not decode page \(frame.pageIndex).") }
        return image
    }

    private func encode(frame: PageFrame, to url: URL, type: NSBitmapImageRep.FileType, quality: Double) throws {
        guard let image = NSImage(data: frame.data)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw ScannerError.outputFailed("Could not encode page \(frame.pageIndex).") }
        let rep = NSBitmapImageRep(cgImage: image)
        guard let data = rep.representation(using: type, properties: type == .jpeg ? [.compressionFactor: quality] : [:]) else { throw ScannerError.outputFailed("Could not encode page \(frame.pageIndex).") }
        try data.write(to: url, options: .atomic)
    }

    private func writePDF(pages: [ExportPage], to url: URL, settings: ExportSettings, offset: Int, total: Int, progress: ((ExportProgress) -> Void)?) async throws -> Int {
        guard let consumer = CGDataConsumer(url: url as CFURL), let context = CGContext(consumer: consumer, mediaBox: nil, nil) else { throw ScannerError.outputFailed("Could not write PDF to \(url.path).") }
        let searchable = settings.outputFormat == .searchablePDF
        var count = 0
        do {
            for (index, page) in pages.enumerated() {
                progress?(.writingPage(page: offset + index + 1, of: total, recognizingText: searchable))
                guard let frame = try page.load() else { continue }
                let image = try decode(frame, quality: frame.isLineart ? 1 : settings.jpegQuality)
                let lines = searchable ? try await recognizeText(in: image, languages: settings.ocrLanguages) : []
                writePDFPage(frame: frame, image: image, lines: lines, context: context)
                count += 1
            }
            guard count > 0 else { throw ScannerError.outputFailed(String(localized: "There are no pages to export.")) }
            context.closePDF()
            return count
        } catch { context.closePDF(); try? FileManager.default.removeItem(at: url); throw error }
    }

    private func writePDFPage(frame: PageFrame, image: CGImage, lines: [RecognizedTextLine], context: CGContext) {
        // Text was read from the gray image; only the picture in the file is 1-bit.
        let image = frame.isLineart ? ScanImageProcessor.bilevel(image) ?? image : image
        let pageBounds = pageBounds(for: frame); var box = pageBounds; let boxData = Data(bytes: &box, count: MemoryLayout<CGRect>.size)
        context.beginPDFPage([kCGPDFContextMediaBox as String: boxData] as CFDictionary); context.interpolationQuality = .high; context.draw(image, in: pageBounds); drawInvisibleText(lines, in: pageBounds, context: context); context.endPDFPage()
    }

    /// Uses Vision's async request: a failed `VNRecognizeTextRequest` is reported both to its completion
    /// handler and by `perform` throwing, and resuming a continuation from both crashed the app.
    nonisolated private func recognizeText(in image: CGImage, languages: [String]) async throws -> [RecognizedTextLine] {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate; request.usesLanguageCorrection = true
        request.recognitionLanguages = (languages.isEmpty ? ["en-US"] : languages).map { Locale.Language(identifier: $0) }
        return try await request.perform(on: image).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            return RecognizedTextLine(text: candidate.string, normalizedBounds: observation.boundingBox.cgRect)
        }
    }

    private func pageBounds(for frame: PageFrame) -> CGRect { let pointsPerPixel = 72.0 / CGFloat(max(frame.resolutionDPI, 1)); return CGRect(x: 0, y: 0, width: CGFloat(frame.width) * pointsPerPixel, height: CGFloat(frame.height) * pointsPerPixel) }

    private func drawInvisibleText(_ lines: [RecognizedTextLine], in pageBounds: CGRect, context: CGContext) {
        context.saveGState(); context.setTextDrawingMode(.invisible); context.textMatrix = .identity
        for lineInfo in lines where !lineInfo.text.isEmpty {
            let n = lineInfo.normalizedBounds; let bounds = CGRect(x: n.minX * pageBounds.width, y: n.minY * pageBounds.height, width: n.width * pageBounds.width, height: n.height * pageBounds.height)
            guard bounds.width > 0, bounds.height > 0 else { continue }
            let font = CTFontCreateWithName("Helvetica" as CFString, max(1, bounds.height * 0.8), nil)
            let attributed = CFAttributedStringCreate(nil, lineInfo.text as CFString, [kCTFontAttributeName: font] as CFDictionary)!; let line = CTLineCreateWithAttributedString(attributed)
            var ascent: CGFloat = 0, descent: CGFloat = 0; let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil)); guard width > 0 else { continue }
            context.saveGState(); context.translateBy(x: bounds.minX, y: bounds.minY); context.scaleBy(x: bounds.width / width, y: 1); context.textPosition = CGPoint(x: 0, y: max(descent, (bounds.height - ascent - descent) * 0.5 + descent)); CTLineDraw(line, context); context.restoreGState()
        }
        context.restoreGState()
    }

    /// The document tokens for one file or the whole batch, from the text Vision reads on
    /// the first pages. Only runs for the tokens the template asks for; any
    /// failure leaves them empty so the export itself is never held up.
    private func documentNaming(for settings: ExportSettings, language: OCRLanguage, people: String, pages: [ExportPage], offset: Int = 0, total: Int? = nil) async -> DocumentNaming {
        let wantsName = settings.filenameTemplate.contains("{name}") && nameSuggester != nil
        let wantsAnalysis = settings.usesDocumentMetadata
        guard wantsName || wantsAnalysis else { return DocumentNaming() }
        var pageTexts: [String] = []
        let pagesToRead = min(pages.count, 3)
        for (index, page) in pages.prefix(pagesToRead).enumerated() {
            onProgress?(.readingText(page: offset + index + 1, of: total ?? pagesToRead))
            guard let frame = try? page.load(), let image = try? decode(frame), let lines = try? await recognizeText(in: image, languages: [language.visionCode]) else { continue }
            pageTexts.append(lines.map(\.text).joined(separator: "\n"))
            // {name} only needs the start; the document's date can be further down.
            if !wantsAnalysis, pageTexts.joined().count >= 400 { break }
        }
        onProgress?(.proposingName)
        var naming = DocumentNaming()
        if wantsName { naming.name = await nameSuggester?.suggestName(forText: pageTexts.joined(separator: "\n")) }
        // Pages are separated by form feeds, so the first page's dates count more.
        if wantsAnalysis { naming.metadata = await DocumentAnalysis.analyze(text: pageTexts.joined(separator: "\u{c}"), scanDate: Date(), people: people, model: documentModel) }
        return naming
    }

    /// `{date}` and `{time}` come from `date`, `{docdate}` from the document
    /// when its date was found; all use the profile's date and time formats.
    static func renderName(_ export: ExportSettings, date: Date, naming: DocumentNaming, page: Int?, side: String?) -> String {
        let metadata = naming.metadata ?? DocumentMetadata()
        let day = text(for: date, pattern: export.dateFormat, fallback: ExportSettings.defaultDateFormat)
        let time = text(for: date, pattern: export.timeFormat, fallback: ExportSettings.defaultTimeFormat)
        let documentDate = documentDay(metadata.date).map { text(for: $0, pattern: export.dateFormat, fallback: ExportSettings.defaultDateFormat) } ?? day
        // In lowercase-with-hyphens style only the words are rewritten; dates,
        // times and the template's own separators keep their characters.
        let hyphens = export.filenameStyle == .lowercaseHyphens
        let words: (String) -> String = { hyphens ? lowercaseHyphenated($0) : $0 }
        let tokens = [("{date}", day), ("{time}", time), ("{name}", words(naming.name ?? DocumentName.fallback)), ("{docdate}", documentDate), ("{sender}", words(metadata.sender)), ("{type}", words(metadata.type)), ("{subject}", words(metadata.subject)), ("{person}", words(metadata.person)), ("{page}", page.map { String(format: "%03d", $0) } ?? "batch"), ("{side}", side ?? "all")]

        // Only literal slashes in the template separate folders. A missing final
        // token still occupies the filename slot, even if every folder is empty.
        func render(_ component: String) -> String {
            var value = component
            for (token, text) in tokens {
                value = value.replacing(token, with: text)
            }
            value = value.replacing(/\ {2,}/, with: " ").replacing(/-{2,}/, with: "-").replacing(/_{2,}/, with: "_")
            // Fold first: a full-width slash or dot can become its ASCII equivalent.
            if hyphens { value = spelledOut(value) }
            let forbidden = CharacterSet(charactersIn: "/:\\?%*|\"<>\n\r\0")
            var safe = value.components(separatedBy: forbidden).joined(separator: "-")
                .trimmingCharacters(in: CharacterSet(charactersIn: " -_.").union(.whitespacesAndNewlines))
            if hyphens { safe = safe.replacing(/\s+/, with: "-").replacing(/-{2,}/, with: "-") }
            return safe
        }
        let parts = export.filenameComponents
        let folders = parts.dropLast().map(render).filter { !$0.isEmpty }
        let filename = render(parts.last ?? "")
        return (folders + [filename.isEmpty ? "Scan" : filename]).joined(separator: "/")
    }

    /// `Rechnung Stadtwerke Müllgebühren` → `rechnung-stadtwerke-muellgebuehren`:
    /// German umlauts and ß are spelled out, other accents dropped, and every
    /// run of anything but a–z and 0–9 becomes one hyphen. Applied to the
    /// words of a name (title, sender, type, subject, person), not to dates.
    static func lowercaseHyphenated(_ words: String) -> String {
        spelledOut(words).replacing(/[^a-z0-9]+/, with: "-").trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    /// Lowercase, umlauts and ß spelled out, other accents dropped.
    private static func spelledOut(_ text: String) -> String {
        var value = text.precomposedStringWithCanonicalMapping.lowercased()
        for (letter, spelled) in [("ä", "ae"), ("ö", "oe"), ("ü", "ue"), ("ß", "ss")] { value = value.replacing(letter, with: spelled) }
        return value.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    private static func text(for date: Date, pattern: String, fallback: String) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = pattern.trimmingCharacters(in: .whitespaces).isEmpty ? fallback : pattern
        return formatter.string(from: date)
    }

    /// `DocumentMetadata.date` is `yyyy-MM-dd`; noon keeps the day in every time zone.
    private static func documentDay(_ iso: String) -> Date? {
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar(identifier: .gregorian).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    private func uniqueURL(folder: URL, name: String, ext: String, replacing saved: URL? = nil) throws -> URL {
        let parts = name.components(separatedBy: "/")
        var parent = folder
        for part in parts.dropLast() {
            guard !part.isEmpty, part != ".", part != ".." else { throw CocoaError(.fileWriteInvalidFileName) }
            parent = parent.appending(component: part, directoryHint: .isDirectory)
            // Check each level before descending so a symlink cannot redirect a scan.
            if let type = try itemType(at: parent) {
                guard type == .typeDirectory else {
                    throw ScannerError.outputFailed(String(localized: "A file or symbolic link blocks the scan folder at \(parent.path)."))
                }
            } else {
                try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false)
            }
        }
        let filename = parts.last ?? "Scan"
        var counter = 1
        while true {
            let suffix = counter == 1 ? "" : "-\(counter)"
            let url = parent.appending(component: "\(filename)\(suffix).\(ext)", directoryHint: .notDirectory)
            let type = try itemType(at: url)
            if type == nil || (url == saved && type == .typeRegular) { return url }
            counter += 1
        }
    }

    /// Unlike fileExists, this also detects dangling symbolic links.
    private func itemType(at url: URL) throws -> FileAttributeType? {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            return attributes[.type] as? FileAttributeType
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    private func fileSize(_ url: URL) -> Int64 { (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0 }
}

private struct RecognizedTextLine: Sendable { let text: String; let normalizedBounds: CGRect }
