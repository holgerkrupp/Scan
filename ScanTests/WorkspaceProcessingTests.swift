import CoreGraphics
import CoreText
import PDFKit
import XCTest
@testable import Scan

/// The workspace keeps the raw scans, shows processed renditions, re-renders
/// them when the processing options change, and exports what it shows.
@MainActor
final class WorkspaceProcessingTests: XCTestCase {
    private struct NoDiscovery: ScannerDiscovery {
        func discover() async -> [ScannerIdentity] { [] }
    }

    private func makeWorkspace(writer: ScanOutputWriter? = nil) -> ScannerWorkspaceViewModel {
        let defaults = UserDefaults(suiteName: "WorkspaceProcessingTests-\(UUID().uuidString)")!
        let workspace = ScannerWorkspaceViewModel(discovery: NoDiscovery(), registry: ScannerDriverRegistry(drivers: []), outputWriter: writer ?? ScanOutputWriter(), profileStore: ScanProfileStore(defaults: defaults))
        var profile = workspace.selectedProfile
        profile.options.processing = ImageProcessingSettings(removeBlankPages: true, whitenPaper: true)
        workspace.updateProfile(profile)
        return workspace
    }

    private func frame(index: Int, paper: CGFloat, textLines: Int, width: Int = 600, height: Int = 800) throws -> PageFrame {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(gray: paper, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        for line in 0..<textLines { context.fill(CGRect(x: 60, y: 100 + line * 50, width: width - 120, height: 6)) }
        let data = try ScanImageProcessor.encodeJPEG(context.makeImage()!, quality: 0.95)
        return PageFrame(pageIndex: index, side: .front, pixelFormat: .jpeg, width: width, height: height, resolutionDPI: 300, data: data)
    }

    private func paperLevel(of page: StoredPage) throws -> Int {
        let image = try XCTUnwrap(NSImage(contentsOf: page.fileURL)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        return ScanImageProcessor.inkStatistics(image).paperLevel
    }

    private func settle(_ workspace: ScannerWorkspaceViewModel) async {
        // Re-processing after a settings change is debounced.
        try? await Task.sleep(for: .milliseconds(400))
        await workspace.waitForProcessing()
    }

    func testChangingAShippedProfileLeavesItAsItIsAndSelectsACopy() throws {
        let workspace = makeWorkspace()
        let shipped = try XCTUnwrap(workspace.profiles.last { $0.isIncluded })
        workspace.selectProfile(id: shipped.id)
        let count = workspace.profiles.count

        var changed = workspace.selectedProfile
        changed.options.acquisition.resolutionDPI = 600
        workspace.updateProfile(changed)
        XCTAssertEqual(workspace.profiles.first { $0.id == shipped.id }, shipped)
        XCTAssertFalse(workspace.selectedProfile.isIncluded)
        XCTAssertEqual(workspace.selectedProfile.name, String(localized: "\(shipped.name) copy"))
        XCTAssertEqual(workspace.selectedProfile.options.acquisition.resolutionDPI, 600)
        XCTAssertEqual(workspace.profiles.count, count + 1)

        changed = workspace.selectedProfile
        changed.options.acquisition.resolutionDPI = 300
        workspace.updateProfile(changed)
        XCTAssertEqual(workspace.profiles.count, count + 1, "later changes edit the copy")

        workspace.deleteSelectedProfile()
        XCTAssertEqual(workspace.profiles.count, count, "the copy can be deleted")
        workspace.selectProfile(id: shipped.id)
        workspace.deleteSelectedProfile()
        XCTAssertEqual(workspace.profiles.first { $0.id == shipped.id }, shipped, "a shipped profile cannot be deleted")
    }

    func testPagesAreProcessedOnArrivalAndBlankOnesHidden() async throws {
        let workspace = makeWorkspace()
        try await workspace.ingest(frame(index: 1, paper: 0.94, textLines: 4))
        try await workspace.ingest(frame(index: 2, paper: 0.94, textLines: 0))
        XCTAssertEqual(workspace.rawPages.count, 2)
        await workspace.waitForProcessing()

        XCTAssertEqual(workspace.pages.count, 1, "the blank page is hidden")
        XCTAssertEqual(workspace.hiddenBlankPageCount, 1)
        XCTAssertEqual(workspace.pendingProcessingCount, 0)
        XCTAssertEqual(workspace.selectedPageID, workspace.pages.first?.id)
        XCTAssertGreaterThanOrEqual(try paperLevel(of: workspace.pages[0]), 250, "the shown page is whitened")
        XCTAssertTrue(workspace.pages[0].fileURL.lastPathComponent.hasPrefix("Page 1 front"))
        XCTAssertTrue(workspace.rawPages[0].fileURL.lastPathComponent.hasPrefix("Raw 1 front"))
    }

    func testChangingProcessingOptionsReRendersTheRawPages() async throws {
        let workspace = makeWorkspace()
        try await workspace.ingest(frame(index: 1, paper: 0.94, textLines: 4))
        try await workspace.ingest(frame(index: 2, paper: 0.94, textLines: 0))
        await workspace.waitForProcessing()
        XCTAssertEqual(workspace.pages.count, 1)

        var profile = workspace.selectedProfile
        profile.options.processing.removeBlankPages = false
        profile.options.processing.whitenPaper = false
        workspace.updateProfile(profile)
        await settle(workspace)

        XCTAssertEqual(workspace.pages.count, 2, "the blank page is back")
        XCTAssertEqual(workspace.hiddenBlankPageCount, 0)
        XCTAssertLessThan(try paperLevel(of: workspace.pages[0]), 248, "no longer whitened")

        // Switching to a profile with the original settings hides it again.
        profile.options.processing.removeBlankPages = true
        workspace.updateProfile(profile)
        await settle(workspace)
        XCTAssertEqual(workspace.pages.count, 1)
    }

    func testRotationAndAlignmentAreKeptAsPerPageEditsAcrossReprocessing() async throws {
        let workspace = makeWorkspace()
        try await workspace.ingest(frame(index: 1, paper: 1, textLines: 4))
        await workspace.waitForProcessing()
        XCTAssertEqual(workspace.pages[0].width, 600)

        await workspace.rotateSelectedPage()
        await workspace.waitForProcessing()
        XCTAssertEqual(workspace.pages[0].width, 800)
        XCTAssertEqual(workspace.pages[0].height, 600)
        XCTAssertEqual(workspace.pageEdits[workspace.pages[0].id]?.quarterTurns, 1)

        // The edit survives a settings change: the page stays rotated.
        var profile = workspace.selectedProfile
        profile.options.processing.paperCleanup = 0.5
        workspace.updateProfile(profile)
        await settle(workspace)
        XCTAssertEqual(workspace.pages[0].width, 800)

        await workspace.alignSelectedPage()
        await workspace.waitForProcessing()
        XCTAssertTrue(workspace.pageEdits[workspace.pages[0].id]?.align ?? false)
        XCTAssertTrue(workspace.effectiveProcessingSettings(for: workspace.pages[0].id).deskew)
    }

    func testRotatingTurnsTheShownPageAsAFullRenderWould() async throws {
        let workspace = makeWorkspace()
        // A dark block in the top-left corner shows which way the page turned.
        let context = CGContext(data: nil, width: 600, height: 800, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(gray: 1, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 600, height: 800))
        context.setFillColor(CGColor(gray: 0, alpha: 1)); context.fill(CGRect(x: 40, y: 560, width: 200, height: 200))
        try await workspace.ingest(PageFrame(pageIndex: 1, side: .front, pixelFormat: .jpeg, width: 600, height: 800, resolutionDPI: 300, data: ScanImageProcessor.encodeJPEG(context.makeImage()!, quality: 0.95)))
        for index in 2...6 { try await workspace.ingest(frame(index: index, paper: 1, textLines: 4)) }
        await workspace.waitForProcessing()
        XCTAssertEqual(workspace.pages.count, 6, "waiting covers the pages of every lane")

        workspace.selectedPageID = workspace.pages[0].id
        await workspace.rotateSelectedPage()
        await workspace.waitForProcessing()
        let turned = try darkCorner(of: workspace.pages[0])

        var profile = workspace.selectedProfile
        profile.options.processing.paperCleanup = 0.5
        workspace.updateProfile(profile)
        await settle(workspace)
        XCTAssertEqual(workspace.pages[0].width, 800)
        XCTAssertEqual(try darkCorner(of: workspace.pages[0]), turned, "the quick turn and a full render agree")
    }

    /// The quarter of the page holding the most ink: 0 and 1 are the top row.
    private func darkCorner(of page: StoredPage) throws -> Int {
        let image = try XCTUnwrap(NSImage(contentsOf: page.fileURL)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let size = 40
        let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        var ink = [0, 0, 0, 0]
        for row in 0..<size { for column in 0..<size { ink[(row < size / 2 ? 0 : 2) + (column < size / 2 ? 0 : 1)] += 255 - Int(pixels[row * size + column]) } }
        return ink.indices.max { ink[$0] < ink[$1] }!
    }

    func testLineartMarkSurvivesProcessingAndRotation() async throws {
        let workspace = makeWorkspace()
        var page = try frame(index: 1, paper: 1, textLines: 4).renumbered(by: 2)
        page.isLineart = true
        try await workspace.ingest(page.renumbered(by: 1))
        await workspace.waitForProcessing()
        XCTAssertEqual(workspace.pages.map(\.isLineart), [true])
        workspace.selectedPageID = workspace.pages[0].id
        await workspace.rotateSelectedPage()
        await workspace.waitForProcessing()
        XCTAssertEqual(workspace.pages.map(\.isLineart), [true])
    }

    func testDeleteAndClearDropRawPagesToo() async throws {
        let workspace = makeWorkspace()
        try await workspace.ingest(frame(index: 1, paper: 1, textLines: 4))
        try await workspace.ingest(frame(index: 2, paper: 1, textLines: 4))
        await workspace.waitForProcessing()
        XCTAssertEqual(workspace.pages.count, 2)

        workspace.selectedPageID = workspace.pages[0].id
        await workspace.deleteSelectedPage()
        XCTAssertEqual(workspace.pages.count, 1)
        XCTAssertEqual(workspace.rawPages.count, 1)
        XCTAssertEqual(workspace.selectedPageID, workspace.pages[0].id)

        await workspace.clearPages()
        XCTAssertTrue(workspace.pages.isEmpty)
        XCTAssertTrue(workspace.rawPages.isEmpty)
        XCTAssertNil(workspace.selectedPageID)
    }

    func testExportWritesTheShownPagesWithoutProcessingAgain() async throws {
        let workspace = makeWorkspace()
        try await workspace.ingest(frame(index: 1, paper: 0.94, textLines: 4))
        try await workspace.ingest(frame(index: 2, paper: 0.94, textLines: 0))
        await workspace.waitForProcessing()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("WorkspaceProcessingTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        workspace.destinationFolder = folder
        var profile = workspace.selectedProfile
        profile.options.export.outputFormat = .pdf; profile.options.export.exportMode = .combinedPDF; profile.options.export.outputDPI = 300
        workspace.updateProfile(profile)
        await settle(workspace)

        await workspace.saveExport()?.value
        XCTAssertEqual(workspace.lastOutputs.count, 1)
        XCTAssertEqual(CGPDFDocument(try XCTUnwrap(workspace.lastOutputs.first) as CFURL)?.numberOfPages, 1, "only the visible page")
    }

    /// The pages are saved before the export returns; their text follows in
    /// the background, in the same file, even when the window is cleared meanwhile.
    func testSavedDocumentGetsItsTextInTheBackground() async throws {
        let workspace = makeWorkspace()
        try await workspace.ingest(textFrame(index: 1, text: "INVOICE 2026"))
        await workspace.waitForProcessing()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("WorkspaceProcessingTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        workspace.destinationFolder = folder
        var profile = workspace.selectedProfile
        profile.options.export.outputFormat = .searchablePDF; profile.options.export.exportMode = .combinedPDF; profile.options.export.filenameTemplate = "Letter {date}"
        workspace.updateProfile(profile)
        await settle(workspace)

        let queued = await workspace.saveExport()
        let export = try XCTUnwrap(queued)
        let saved = try XCTUnwrap(workspace.lastOutputs.first)
        XCTAssertEqual(PDFDocument(url: saved)?.pageCount, 1, "the pages are on disk before their text is read")
        XCTAssertFalse(PDFDocument(url: saved)?.string?.contains("INVOICE") == true)
        XCTAssertTrue(workspace.isSavingShownPages)
        await workspace.clearPages()

        let result = await export.value
        XCTAssertEqual(result.outputURLs, [saved], "the finished file takes the saved one's place")
        XCTAssertTrue(PDFDocument(url: saved)?.string?.contains("INVOICE") == true)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [saved.lastPathComponent])
        XCTAssertEqual(workspace.exportsInProgress, 0)
        XCTAssertTrue(workspace.lastOutputs.isEmpty, "a cleared window is not filled again")
    }

    /// Keep Vision in the test, but make naming independent of Apple Intelligence.
    private struct TestNamer: DocumentNameSuggesting, DocumentModel {
        func suggestName(forText text: String) async -> String? {
            let words = ["ALPHA", "BRAVO", "CHARLIE", "DELTA"].filter { text.uppercased().contains($0) }
            return words.isEmpty ? nil : words.joined(separator: "-")
        }

        nonisolated func reply(toPrompt prompt: String) async -> DocumentModelReply? { nil }
    }

    func testSheetAndPageNamingUseOnlyTheFilesContentOrShareOneAnalysis() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let frames = try ["ALPHA", "BRAVO", "CHARLIE", "DELTA"].enumerated().map { index, text in
            try textFrame(index: index + 1, text: text, side: index.isMultiple(of: 2) ? .front : .back)
        }
        let writer = ScanOutputWriter(nameSuggester: TestNamer(), documentModel: TestNamer())
        var analyses = 0
        writer.onProgress = { if $0 == .proposingName { analyses += 1 } }
        var options = ScanOptions(export: ExportSettings(exportMode: .separateSheets, filenameTemplate: "{name}-{person}"))
        let people = "A = ALPHA\nB = BRAVO\nC = CHARLIE\nD = DELTA"
        let sheets = try await writer.write(frames: frames, options: options, destinationFolder: folder, people: people)
        XCTAssertEqual(sheets.outputURLs.map(\.lastPathComponent), ["ALPHA-BRAVO-A.pdf", "CHARLIE-DELTA-C.pdf"])
        XCTAssertEqual(analyses, 2)

        options.export.exportMode = .separateFiles
        let pages = try await writer.write(frames: frames, options: options, destinationFolder: folder, people: people)
        XCTAssertEqual(pages.outputURLs.map(\.lastPathComponent), ["ALPHA-A.pdf", "BRAVO-B.pdf", "CHARLIE-C.pdf", "DELTA-D.pdf"])
        XCTAssertEqual(analyses, 6)

        options.export.filenameAnalysis = .batch
        options.export.filenameTemplate = "{name}-{page}-{side}"
        let batch = try await writer.write(frames: frames, options: options, destinationFolder: folder)
        XCTAssertEqual(batch.outputURLs.map(\.lastPathComponent), ["001-front", "002-back", "003-front", "004-back"].map { "ALPHA-BRAVO-CHARLIE-\($0).pdf" })
        XCTAssertEqual(analyses, 7)
    }

    func testBackgroundExportReplacesTemporaryNamesAccordingToProfile() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let workspace = makeWorkspace(writer: ScanOutputWriter(nameSuggester: TestNamer()))
        try await workspace.ingest(textFrame(index: 1, text: "ALPHA"))
        try await workspace.ingest(textFrame(index: 2, text: "BRAVO"))
        await workspace.waitForProcessing()
        for scope in [FilenameAnalysis.perFile, .batch] {
            let destination = folder.appending(path: scope.rawValue)
            var profile = workspace.selectedProfile
            profile.options.export = ExportSettings(outputFormat: .searchablePDF, exportMode: .separateSheets, filenameAnalysis: scope, filenameTemplate: "{name}")
            workspace.updateProfile(profile)
            let queued = await workspace.saveExport(destinationOverride: destination)
            let task = try XCTUnwrap(queued)
            XCTAssertEqual(workspace.lastOutputs.map(\.lastPathComponent), ["Scan.pdf", "Scan-2.pdf"])
            let result = await task.value
            let expected = scope == .perFile ? ["ALPHA.pdf", "BRAVO.pdf"] : ["ALPHA-BRAVO.pdf", "ALPHA-BRAVO-2.pdf"]
            XCTAssertEqual(result.outputURLs.map(\.lastPathComponent), expected)
            XCTAssertEqual(workspace.lastOutputs, result.outputURLs)
            XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: destination.path)), Set(expected))
            for (url, word) in zip(result.outputURLs, ["ALPHA", "BRAVO"]) {
                XCTAssertTrue(PDFDocument(url: url)?.string?.contains(word) == true)
            }
        }
    }

    func testBackgroundExportFilesIntoDocumentFolders() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let workspace = makeWorkspace(writer: ScanOutputWriter(nameSuggester: TestNamer()))
        try await workspace.ingest(textFrame(index: 1, text: "ALPHA"))
        try await workspace.ingest(textFrame(index: 2, text: "BRAVO"))
        await workspace.waitForProcessing()
        for scope in [FilenameAnalysis.perFile, .batch] {
            let destination = folder.appending(path: scope.rawValue)
            var profile = workspace.selectedProfile
            profile.options.export = ExportSettings(exportMode: .separateSheets, filenameAnalysis: scope, filenameTemplate: "Archive/{name}/Letter")
            workspace.updateProfile(profile)
            let queued = await workspace.saveExport(destinationOverride: destination)
            let task = try XCTUnwrap(queued)
            XCTAssertEqual(workspace.lastOutputs, ["Letter.pdf", "Letter-2.pdf"].map { destination.appending(path: $0) })
            let result = await task.value
            let expected = scope == .perFile ? ["ALPHA/Letter.pdf", "BRAVO/Letter.pdf"] : ["ALPHA-BRAVO/Letter.pdf", "ALPHA-BRAVO/Letter-2.pdf"]
            XCTAssertEqual(result.outputURLs, expected.map { destination.appending(path: "Archive/" + $0) })
            XCTAssertEqual(workspace.lastOutputs, result.outputURLs)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), ["Archive"])
            for url in result.outputURLs { XCTAssertEqual(PDFDocument(url: url)?.pageCount, 1) }
        }
    }

    private func textFrame(index: Int, text: String, side: PageSide = .front) throws -> PageFrame {
        let width = 1240, height = 1754
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 80, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: CGColor(gray: 0, alpha: 1)]))
        context.textPosition = CGPoint(x: 120, y: height - 300)
        CTLineDraw(line, context)
        let data = try ScanImageProcessor.encodeJPEG(try XCTUnwrap(context.makeImage()), quality: 0.95)
        return PageFrame(pageIndex: index, side: side, pixelFormat: .jpeg, width: width, height: height, resolutionDPI: 300, data: data)
    }
}
