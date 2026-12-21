import Foundation

nonisolated enum ScanTrace {
    static let notificationName = Notification.Name("ScanTraceNotification")
    static let messageKey = "message"
    static func post(_ message: String) { NotificationCenter.default.post(name: notificationName, object: nil, userInfo: [messageKey: message]) }
}

nonisolated struct USBDeviceID: Hashable, Sendable, Codable {
    let vendorID: UInt16
    let productID: UInt16
    var displayString: String { String(format: "0x%04x/0x%04x", vendorID, productID) }
}

extension RawRepresentable where RawValue == String {
    /// The raw value is the English label; translations live in Localizable.xcstrings.
    nonisolated var localizedName: String { String(localized: String.LocalizationValue(rawValue)) }
}

nonisolated enum ScannerConnectionKind: String, Sendable, Codable { case usb = "USB"; case imageCapture = "Image Capture"; case wifi = "Wi-Fi" }

nonisolated struct ScannerIdentity: Identifiable, Hashable, Sendable, Codable {
    let name: String
    let manufacturer: String
    let model: String
    let serialNumber: String?
    let connectionKind: ScannerConnectionKind
    let usbDeviceID: USBDeviceID?
    let locationID: UInt32?
    let persistentID: String?
    var id: String {
        if let persistentID, !persistentID.isEmpty { return "\(connectionKind.rawValue)-\(persistentID)" }
        return "\(connectionKind.rawValue)-\(usbDeviceID?.displayString ?? name)-\(serialNumber ?? "unknown")-\(locationID ?? 0)"
    }
    init(name: String, manufacturer: String, model: String, serialNumber: String?, connectionKind: ScannerConnectionKind, usbDeviceID: USBDeviceID?, locationID: UInt32?, persistentID: String? = nil) {
        self.name = name; self.manufacturer = manufacturer; self.model = model; self.serialNumber = serialNumber; self.connectionKind = connectionKind; self.usbDeviceID = usbDeviceID; self.locationID = locationID; self.persistentID = persistentID
    }
    var subtitle: String {
        let idText = usbDeviceID?.displayString ?? connectionKind.localizedName
        if let serialNumber, !serialNumber.isEmpty { return "\(idText) - \(serialNumber)" }
        return idText
    }
}

nonisolated enum ScanSource: String, CaseIterable, Identifiable, Sendable, Codable { case adfFront = "ADF Front"; case adfBack = "ADF Back"; case adfDuplex = "ADF Duplex"; case flatbed = "Flatbed"; var id: String { rawValue } }
/// `automatic` scans in color and keeps color only on the pages that have some.
nonisolated enum ScanColorMode: String, CaseIterable, Identifiable, Sendable, Codable { case automatic = "Automatic"; case color = "Color"; case gray = "Gray"; case lineart = "Lineart"; var id: String { rawValue } }
nonisolated enum ScanOutputFormat: String, CaseIterable, Identifiable, Sendable, Codable {
    case pdf = "PDF", searchablePDF = "Searchable PDF", jpeg = "JPEG", png = "PNG", tiff = "TIFF"
    var id: String { rawValue }

    var fileExtension: String {
        switch self {
        case .pdf, .searchablePDF: "pdf"
        case .jpeg: "jpg"
        case .png: "png"
        case .tiff: "tiff"
        }
    }
}
nonisolated enum ScanExportMode: String, CaseIterable, Identifiable, Sendable, Codable { case combinedPDF = "One combined PDF"; case separateSheets = "One file per sheet"; case separateFiles = "Separate per-page files"; var id: String { rawValue } }

nonisolated enum ScanFileSizePreset: String, CaseIterable, Identifiable, Sendable, Codable {
    case small = "Small", balanced = "Balanced", highQuality = "High Quality", lossless = "Lossless", custom = "Custom"
    var id: String { rawValue }
    /// Preset contract: output DPI, output color, lossy quality, and lossless choice.
    var documentedMapping: (outputDPI: Int, colorMode: ScanColorMode, quality: Double, lossless: Bool) {
        switch self { case .small: (150, .gray, 0.70, false); case .balanced: (200, .gray, 0.82, false); case .highQuality: (300, .color, 0.92, false); case .lossless: (600, .color, 1.0, true); case .custom: (0, .color, 0.90, false) }
    }
}

nonisolated enum PageRotation: Int, CaseIterable, Identifiable, Sendable, Codable { case degrees0 = 0, degrees90 = 90, degrees180 = 180, degrees270 = 270; var id: Int { rawValue } }

nonisolated struct AcquisitionSettings: Hashable, Sendable, Codable {
    var source: ScanSource = .adfDuplex
    var colorMode: ScanColorMode = .color
    var resolutionDPI: Int = 300
    /// Ask the scanner to read ahead from the ADF into its own memory while the
    /// host is still transferring the previous sheet. Only honoured by backends
    /// whose capabilities report `supportsScannerBuffering`.
    var scannerBuffering = false
    /// Let the scanner compress pages to JPEG itself so far less data crosses
    /// USB. The JPEG quality argument follows `ExportSettings.jpegQuality`.
    /// Only honoured by backends whose capabilities report `supportsHardwareCompression`.
    var hardwareCompression = false
    /// Ask whether to go on when the feeder runs out or jams, so a long
    /// document can be loaded in several stacks. Off, a jam saves the pages
    /// scanned before it when the profile saves automatically.
    var asksToContinueWhenFeederEmpties = false

    init(source: ScanSource = .adfDuplex, colorMode: ScanColorMode = .color, resolutionDPI: Int = 300, scannerBuffering: Bool = false, hardwareCompression: Bool = false, asksToContinueWhenFeederEmpties: Bool = false) {
        self.source = source; self.colorMode = colorMode; self.resolutionDPI = resolutionDPI; self.scannerBuffering = scannerBuffering; self.hardwareCompression = hardwareCompression; self.asksToContinueWhenFeederEmpties = asksToContinueWhenFeederEmpties
    }

    private enum CodingKeys: String, CodingKey { case source, colorMode, resolutionDPI, scannerBuffering, hardwareCompression, asksToContinueWhenFeederEmpties }

    // Profiles saved before `scannerBuffering` existed must keep decoding.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        source = try container.decode(ScanSource.self, forKey: .source)
        colorMode = try container.decode(ScanColorMode.self, forKey: .colorMode)
        resolutionDPI = try container.decode(Int.self, forKey: .resolutionDPI)
        scannerBuffering = try container.decodeIfPresent(Bool.self, forKey: .scannerBuffering) ?? false
        hardwareCompression = try container.decodeIfPresent(Bool.self, forKey: .hardwareCompression) ?? false
        asksToContinueWhenFeederEmpties = try container.decodeIfPresent(Bool.self, forKey: .asksToContinueWhenFeederEmpties) ?? false
    }
}
nonisolated struct ImageProcessingSettings: Hashable, Sendable, Codable {
    var removeBlankPages: Bool
    /// Crops to the content's bounding box, removing the paper margins.
    var autoCrop: Bool
    /// Straightens the sheet and crops to the page inside its edges
    /// (`PageAlignment`), like ScanSnap Home's automatic alignment.
    var deskew: Bool
    var autoRotate: Bool
    /// Turns each page so its text reads upright, judged by Apple's on-device
    /// text recognition (`TextOrientationDetector`); also fixes upside-down
    /// pages. Pages without enough text fall back to `autoRotate`.
    var aiOrientation: Bool
    var rotation: PageRotation
    /// Raises near-white page tones toward white. Zero preserves the scanner's
    /// original tonal range; one provides the strongest paper-shadow cleanup.
    var paperCleanup: Double
    /// Measures each page's paper level and stretches it to white, the way
    /// ScanSnap Home renders plain paper white although the scanner delivers
    /// it as light gray (`ScanImageProcessor.whitenPaper`).
    var whitenPaper: Bool

    init(
        removeBlankPages: Bool = false,
        autoCrop: Bool = false,
        deskew: Bool = false,
        autoRotate: Bool = false,
        aiOrientation: Bool = false,
        rotation: PageRotation = .degrees0,
        paperCleanup: Double = 0,
        whitenPaper: Bool = false
    ) {
        self.removeBlankPages = removeBlankPages
        self.autoCrop = autoCrop
        self.deskew = deskew
        self.autoRotate = autoRotate
        self.aiOrientation = aiOrientation
        self.rotation = rotation
        self.paperCleanup = paperCleanup
        self.whitenPaper = whitenPaper
    }

    private enum CodingKeys: String, CodingKey {
        case removeBlankPages, autoCrop, deskew, autoRotate, aiOrientation, rotation, paperCleanup, whitenPaper
    }

    // Keep profiles written before paper cleanup was introduced readable and
    // visually unchanged until the user opts into the adjustment.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        removeBlankPages = try container.decodeIfPresent(Bool.self, forKey: .removeBlankPages) ?? false
        autoCrop = try container.decodeIfPresent(Bool.self, forKey: .autoCrop) ?? false
        deskew = try container.decodeIfPresent(Bool.self, forKey: .deskew) ?? false
        autoRotate = try container.decodeIfPresent(Bool.self, forKey: .autoRotate) ?? false
        aiOrientation = try container.decodeIfPresent(Bool.self, forKey: .aiOrientation) ?? false
        rotation = try container.decodeIfPresent(PageRotation.self, forKey: .rotation) ?? .degrees0
        paperCleanup = try container.decodeIfPresent(Double.self, forKey: .paperCleanup) ?? 0
        whitenPaper = try container.decodeIfPresent(Bool.self, forKey: .whitenPaper) ?? false
    }
}
nonisolated enum FilenameAnalysis: String, Sendable, Codable {
    case perFile, batch
}

nonisolated struct ExportSettings: Hashable, Sendable, Codable {
    var outputFormat: ScanOutputFormat = .pdf
    var sizePreset: ScanFileSizePreset = .balanced
    var outputDPI: Int = 200
    var jpegQuality: Double = 0.82
    var exportMode: ScanExportMode = .combinedPDF
    var filenameAnalysis: FilenameAnalysis = .perFile
    var combinesPages: Bool {
        (outputFormat == .pdf || outputFormat == .searchablePDF) && exportMode == .combinedPDF
    }
    var usesDocumentMetadata: Bool {
        ["{docdate}", "{sender}", "{type}", "{subject}", "{person}"].contains(where: filenameTemplate.contains)
    }
    var usesDocumentContent: Bool { filenameTemplate.contains("{name}") || usesDocumentMetadata }

    /// `{name}` is proposed from the document's text by the on-device model.
    var filenameTemplate = ExportSettings.defaultFilenameTemplate
    var filenameComponents: [String] {
        filenameTemplate.components(separatedBy: "/").filter { !$0.isEmpty }
    }

    /// Avoid creating provisional folders from incomplete document metadata.
    var quickSaveTemplate: String {
        let parts = filenameComponents
        guard parts.count > 1, let filename = parts.last else { return filenameTemplate }
        var folders = self
        folders.filenameTemplate = parts.dropLast().joined(separator: "/")
        return folders.usesDocumentContent ? filename : filenameTemplate
    }

    static let defaultFilenameTemplate = "{date}-{time}-{name}"
    static let previousDefaultFilenameTemplate = "Scan-{date}-{page}"
    /// Languages Vision reads a Searchable PDF in: the Mac's language when
    /// it is offered, and English.
    var ocrLanguages: [String] = ExportSettings.defaultOCRLanguages()
    var automaticallySaveAfterScanning = true
    /// Patterns for `{date}`/`{docdate}` and `{time}`, in `DateFormatter`
    /// notation; an empty one uses the default.
    var dateFormat = ExportSettings.defaultDateFormat
    var timeFormat = ExportSettings.defaultTimeFormat
    static let defaultDateFormat = "yyyy-MM-dd"
    static func defaultOCRLanguages(preferred: [String] = Locale.preferredLanguages) -> [String] {
        let mac = ScanProfile.documentLanguages(preferred: preferred)[0]
        return mac == "en-US" ? ["en-US"] : [mac, "en-US"]
    }
    static let defaultTimeFormat = "HH-mm-ss"
    var filenameStyle: FilenameStyle = .asWritten
    /// The folder this profile saves to, as a security-scoped bookmark; nil uses the default saving location.
    var destinationBookmark: Data? = nil
    /// The path of that folder, for display.
    var destinationPath: String? = nil
    /// Opens a new email with the saved files attached.
    var attachToEmail = false
}

/// How the rendered file name is spelled.
nonisolated enum FilenameStyle: String, CaseIterable, Identifiable, Sendable, Codable {
    /// As the tokens give it: `2026-04-26 Rechnung Stadtwerke Müllgebühren`.
    case asWritten
    /// `2026-04-26-rechnung-stadtwerke-muellgebuehren`: lowercase, umlauts
    /// spelled out, everything else joined by hyphens.
    case lowercaseHyphens
    var id: String { rawValue }
}

nonisolated extension ExportSettings {
    // Profiles saved before a field existed must keep decoding. Being in an
    // extension, this initializer leaves the memberwise one in place.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        outputFormat = try container.decodeIfPresent(ScanOutputFormat.self, forKey: .outputFormat) ?? outputFormat
        sizePreset = try container.decodeIfPresent(ScanFileSizePreset.self, forKey: .sizePreset) ?? sizePreset
        outputDPI = try container.decodeIfPresent(Int.self, forKey: .outputDPI) ?? outputDPI
        jpegQuality = try container.decodeIfPresent(Double.self, forKey: .jpegQuality) ?? jpegQuality
        exportMode = try container.decodeIfPresent(ScanExportMode.self, forKey: .exportMode) ?? exportMode
        // Older profiles shared the naming analysis across the whole batch.
        filenameAnalysis = try container.decodeIfPresent(FilenameAnalysis.self, forKey: .filenameAnalysis) ?? .batch
        filenameTemplate = try container.decodeIfPresent(String.self, forKey: .filenameTemplate) ?? filenameTemplate
        ocrLanguages = try container.decodeIfPresent([String].self, forKey: .ocrLanguages) ?? ocrLanguages
        automaticallySaveAfterScanning = try container.decodeIfPresent(Bool.self, forKey: .automaticallySaveAfterScanning) ?? automaticallySaveAfterScanning
        dateFormat = try container.decodeIfPresent(String.self, forKey: .dateFormat) ?? dateFormat
        timeFormat = try container.decodeIfPresent(String.self, forKey: .timeFormat) ?? timeFormat
        filenameStyle = try container.decodeIfPresent(FilenameStyle.self, forKey: .filenameStyle) ?? filenameStyle
        destinationBookmark = try container.decodeIfPresent(Data.self, forKey: .destinationBookmark)
        destinationPath = try container.decodeIfPresent(String.self, forKey: .destinationPath)
        attachToEmail = try container.decodeIfPresent(Bool.self, forKey: .attachToEmail) ?? attachToEmail
    }
}

nonisolated struct ScanOptions: Hashable, Sendable, Codable {
    var acquisition: AcquisitionSettings
    var processing: ImageProcessingSettings
    var export: ExportSettings
    init(acquisition: AcquisitionSettings = .init(), processing: ImageProcessingSettings = .init(), export: ExportSettings = .init()) { self.acquisition = acquisition; self.processing = processing; self.export = export }
    // Compatibility accessors retain the proven S1500 command code API.
    var source: ScanSource { get { acquisition.source } set { acquisition.source = newValue } }
    var colorMode: ScanColorMode { get { acquisition.colorMode } set { acquisition.colorMode = newValue } }
    var resolutionDPI: Int { get { acquisition.resolutionDPI } set { acquisition.resolutionDPI = newValue } }
    var outputFormat: ScanOutputFormat { get { export.outputFormat } set { export.outputFormat = newValue } }
    var removeBlankPages: Bool { get { processing.removeBlankPages } set { processing.removeBlankPages = newValue } }
    var deskew: Bool { get { processing.deskew } set { processing.deskew = newValue } }
    var autoCrop: Bool { get { processing.autoCrop } set { processing.autoCrop = newValue } }
    var autoRotate: Bool { get { processing.autoRotate } set { processing.autoRotate = newValue } }
    /// What the scanner itself is asked for: `automatic` is decided per page after a color scan.
    var forScanner: ScanOptions { var options = self; if options.acquisition.colorMode == .automatic { options.acquisition.colorMode = .color }; return options }
    /// Automatic and Lineart are deliberate choices a preset keeps.
    mutating func applyPreset(_ preset: ScanFileSizePreset) { export.sizePreset = preset; guard preset != .custom else { return }; let mapping = preset.documentedMapping; export.outputDPI = mapping.outputDPI; export.jpegQuality = mapping.quality; if acquisition.colorMode != .automatic, acquisition.colorMode != .lineart { acquisition.colorMode = mapping.colorMode } }
}

nonisolated struct ScanProfile: Identifiable, Hashable, Sendable, Codable {
    let id: UUID; var name: String; var options: ScanOptions
    /// Shipped with the app: cannot be renamed or deleted, and changing a setting makes a copy.
    var isIncluded: Bool
    /// For menus: a profile whose name was cleared must not show as an empty row.
    var displayName: String { name.isEmpty ? String(localized: "Untitled profile") : name }
    init(id: UUID = UUID(), isIncluded: Bool = false, name: String, options: ScanOptions) { self.id = id; self.isIncluded = isIncluded; self.name = name; self.options = options }
    /// Profiles saved before `isIncluded` existed must keep decoding.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        options = try container.decode(ScanOptions.self, forKey: .options)
        isIncluded = try container.decodeIfPresent(Bool.self, forKey: .isIncluded) ?? false
    }
    /// For paper documents: both sides, 300 dpi, color kept only on the
    /// pages that have some, straightened to the sheet, a searchable PDF
    /// named after the document's date, type, subject and person.
    static let documents = ScanProfile(isIncluded: true, name: String(localized: "Documents (best quality)"), options: ScanOptions(acquisition: AcquisitionSettings(source: .adfDuplex, colorMode: .automatic, resolutionDPI: 300), processing: ImageProcessingSettings(removeBlankPages: true, deskew: true, autoRotate: true, aiOrientation: true, whitenPaper: true), export: ExportSettings(outputFormat: .searchablePDF, sizePreset: .highQuality, outputDPI: 300, jpegQuality: 0.92, filenameTemplate: "{docdate} {type} {subject} {person}", ocrLanguages: documentLanguages())))
    /// The languages the inspector offers for the searchable PDF's text,
    /// the Mac's own first when it is one of them: letters are rarely only
    /// in English, and accents or umlauts read as English come out wrong.
    static func documentLanguages(preferred: [String] = Locale.preferredLanguages) -> [String] {
        let offered = ["en-US", "de-DE", "fr-FR", "es-ES"]
        guard let mac = preferred.first.map({ String($0.prefix(2)) }), let first = offered.first(where: { $0.hasPrefix(mac) }) else { return offered }
        return [first] + offered.filter { $0 != first }
    }
    /// The English names the shipped profiles were saved under before they were translated.
    static let shippedNames = ["Documents (best quality)", "Duplex PDF 300 dpi color", "Duplex searchable PDF", "Single-sided JPEG"]
    static let defaults: [ScanProfile] = [
        documents,
        ScanProfile(isIncluded: true, name: String(localized: "Duplex PDF 300 dpi color"), options: ScanOptions(acquisition: AcquisitionSettings(source: .adfDuplex, colorMode: .color, resolutionDPI: 300), processing: ImageProcessingSettings(removeBlankPages: true, autoCrop: true, deskew: true, autoRotate: true, aiOrientation: true, whitenPaper: true), export: ExportSettings(outputFormat: .pdf, sizePreset: .highQuality, outputDPI: 300, jpegQuality: 0.92))),
        ScanProfile(isIncluded: true, name: String(localized: "Duplex searchable PDF"), options: ScanOptions(acquisition: AcquisitionSettings(source: .adfDuplex, colorMode: .color, resolutionDPI: 300), processing: ImageProcessingSettings(removeBlankPages: true, autoCrop: true, deskew: true, autoRotate: true, aiOrientation: true, whitenPaper: true), export: ExportSettings(outputFormat: .searchablePDF, sizePreset: .highQuality, outputDPI: 300, jpegQuality: 0.92, ocrLanguages: ["en-US"]))),
        ScanProfile(isIncluded: true, name: String(localized: "Single-sided JPEG"), options: ScanOptions(acquisition: AcquisitionSettings(source: .adfFront, colorMode: .color, resolutionDPI: 300), processing: ImageProcessingSettings(whitenPaper: true), export: ExportSettings(outputFormat: .jpeg, sizePreset: .highQuality, outputDPI: 300, jpegQuality: 0.92, exportMode: .separateFiles)))
    ]
}

nonisolated struct ScannerCapabilities: Equatable, Sendable, Codable {
    struct ScanArea: Equatable, Sendable, Codable { let width: Double; let height: Double; let unit: String }
    let sources: [ScanSource]; let colorModes: [ScanColorMode]; let resolutionsDPI: [Int]; let outputFormats: [ScanOutputFormat]
    /// Some Image Capture devices expose different resolution sets for the
    /// flatbed and document feeder.  Keep that distinction rather than
    /// advertising a union that may fail after the user has selected a source.
    let resolutionsBySource: [ScanSource: [Int]]
    let scanArea: ScanArea?
    let supportsDuplex: Bool
    /// The scanner can read ahead from the ADF into internal memory (Fujitsu "buffer mode").
    let supportsScannerBuffering: Bool
    /// The scanner can deliver pages as JPEG (Fujitsu window compression 0x81).
    let supportsHardwareCompression: Bool
    let unsupportedReason: String?
    init(sources: [ScanSource], colorModes: [ScanColorMode], resolutionsDPI: [Int], resolutionsBySource: [ScanSource: [Int]] = [:], outputFormats: [ScanOutputFormat] = ScanOutputFormat.allCases, scanArea: ScanArea? = nil, supportsDuplex: Bool, supportsScannerBuffering: Bool = false, supportsHardwareCompression: Bool = false, unsupportedReason: String? = nil) {
        self.sources = sources; self.colorModes = colorModes; self.resolutionsDPI = resolutionsDPI; self.resolutionsBySource = resolutionsBySource; self.outputFormats = outputFormats; self.scanArea = scanArea; self.supportsDuplex = supportsDuplex; self.supportsScannerBuffering = supportsScannerBuffering; self.supportsHardwareCompression = supportsHardwareCompression; self.unsupportedReason = unsupportedReason
    }
    /// `automatic` is a color scan, decided per page afterwards.
    func supports(_ mode: ScanColorMode) -> Bool { colorModes.contains(mode == .automatic ? .color : mode) }
    func resolutions(for source: ScanSource) -> [Int] { resolutionsBySource[source] ?? resolutionsDPI }
    func validate(_ options: ScanOptions) throws {
        guard sources.contains(options.acquisition.source) else { throw ScannerError.unsupportedOption("Source \(options.acquisition.source.rawValue) is not supported.") }
        guard supports(options.acquisition.colorMode) else { throw ScannerError.unsupportedOption("Mode \(options.acquisition.colorMode.rawValue) is not supported.") }
        guard resolutions(for: options.acquisition.source).contains(options.acquisition.resolutionDPI) else { throw ScannerError.unsupportedOption("Resolution \(options.acquisition.resolutionDPI) dpi is not supported for \(options.acquisition.source.rawValue).") }
        guard outputFormats.contains(options.export.outputFormat) else { throw ScannerError.unsupportedOption("\(options.export.outputFormat.rawValue) output is not supported by this scanner backend.") }
        if options.acquisition.source == .adfDuplex && !supportsDuplex { throw ScannerError.unsupportedOption("Duplex scanning is not supported.") }
        if options.acquisition.scannerBuffering && !supportsScannerBuffering { throw ScannerError.unsupportedOption("Scanner buffering is not available for this scanner.") }
        if options.acquisition.hardwareCompression && !supportsHardwareCompression { throw ScannerError.unsupportedOption("Hardware JPEG compression is not available for this scanner.") }
    }
}

nonisolated enum PageSide: String, Sendable, Codable { case front, back, unknown }
nonisolated enum PagePixelFormat: String, Sendable, Codable { case jpeg, png, tiff, rgb8, gray8, unknown }
/// `isLineart` marks a page scanned in Lineart mode: PDFs store it as a 1-bit image.
nonisolated struct PageFrame: Identifiable, Sendable, Codable { var isLineart = false; let id: UUID; let pageIndex: Int; let side: PageSide; let pixelFormat: PagePixelFormat; let width: Int; let height: Int; let resolutionDPI: Int; let data: Data; init(id: UUID = UUID(), pageIndex: Int, side: PageSide, pixelFormat: PagePixelFormat, width: Int, height: Int, resolutionDPI: Int, data: Data) { self.id = id; self.pageIndex = pageIndex; self.side = side; self.pixelFormat = pixelFormat; self.width = width; self.height = height; self.resolutionDPI = resolutionDPI; self.data = data } }
nonisolated struct StoredPage: Identifiable, Sendable { let isLineart: Bool; let id: UUID; let pageIndex: Int; let side: PageSide; let pixelFormat: PagePixelFormat; let width: Int; let height: Int; let resolutionDPI: Int; var fileURL: URL; nonisolated init(frame: PageFrame, fileURL: URL) { isLineart = frame.isLineart; id = frame.id; pageIndex = frame.pageIndex; side = frame.side; pixelFormat = frame.pixelFormat; width = frame.width; height = frame.height; resolutionDPI = frame.resolutionDPI; self.fileURL = fileURL } }

nonisolated enum ScannerStatus: Equatable, Sendable {
    case disconnected, idle, scanning(progress: Double?, pagesScanned: Int), error(String)
    var displayText: String { switch self { case .disconnected: String(localized: "No scanner connected"); case .idle: String(localized: "Ready"); case let .scanning(progress, pages): if let progress { "\(String(localized: "Scanning \(pages) pages")) - \(progress.formatted(.percent.precision(.fractionLength(0))))" } else { String(localized: "Scanning \(pages) pages") }; case let .error(message): message } }
}
nonisolated struct ScanJobResult: Sendable { let outputURLs: [URL]; let pagesScanned: Int; let outputByteCount: Int64 }
nonisolated enum ScannerError: LocalizedError, Equatable {
    case deviceNotFound, feederEmpty, unsupportedDevice(String), unsupportedOption(String), transportUnavailable(String), protocolNotImplemented(String), scanCancelled, outputFailed(String)
    var errorDescription: String? { switch self { case .deviceNotFound: String(localized: "No compatible scanner was found."); case .feederEmpty: String(localized: "The document feeder is empty."); case let .unsupportedDevice(message), let .unsupportedOption(message), let .transportUnavailable(message), let .protocolNotImplemented(message), let .outputFailed(message): message; case .scanCancelled: String(localized: "The scan was cancelled.") } }
}

nonisolated struct ScanProfileStore {
    private let defaults: UserDefaults; private let key = "scan.profiles.v2"; private let selectedKey = "scan.selectedProfile"
    init(defaults: UserDefaults) { self.defaults = defaults }
    func load() -> [ScanProfile] { guard let data = defaults.data(forKey: key), let profiles = try? JSONDecoder().decode([ScanProfile].self, from: data), !profiles.isEmpty else { return ScanProfile.defaults }; return markingIncludedProfiles(migratingFilenameTemplates(addingDocumentsProfile(profiles))) }
    /// Once per installation, saved profiles get the Documents profile at the
    /// top. The profile in use stays selected, even when it was only the first.
    private func addingDocumentsProfile(_ profiles: [ScanProfile]) -> [ScanProfile] {
        guard !defaults.bool(forKey: Self.documentsProfileAddedKey) else { return profiles }
        defaults.set(true, forKey: Self.documentsProfileAddedKey)
        guard !profiles.contains(where: { [ScanProfile.documents.name, ScanProfile.shippedNames[0]].contains($0.name) }) else { return profiles }
        if defaults.string(forKey: selectedKey) == nil, let first = profiles.first { defaults.set(first.id.uuidString, forKey: selectedKey) }
        let added = [ScanProfile(isIncluded: true, name: ScanProfile.documents.name, options: ScanProfile.documents.options)] + profiles
        save(added)
        return added
    }
    /// Once per installation, saved profiles still on the previous default
    /// template move to the current one; templates the user wrote are kept.
    private func migratingFilenameTemplates(_ profiles: [ScanProfile]) -> [ScanProfile] {
        let migratedKey = "scan.profiles.filenameTemplateWithName"
        guard !defaults.bool(forKey: migratedKey) else { return profiles }
        let migrated = profiles.map { profile in var profile = profile; if profile.options.export.filenameTemplate == ExportSettings.previousDefaultFilenameTemplate { profile.options.export.filenameTemplate = ExportSettings.defaultFilenameTemplate }; return profile }
        save(migrated); defaults.set(true, forKey: migratedKey)
        return migrated
    }
    /// Once per installation: a profile saved before `isIncluded` existed is
    /// marked as shipped when it still has a shipped name and the shipped
    /// settings, and gets the translated name. One the user changed stays theirs.
    private func markingIncludedProfiles(_ profiles: [ScanProfile]) -> [ScanProfile] {
        let markedKey = "scan.profiles.includedProfilesMarked"
        guard !defaults.bool(forKey: markedKey) else { return profiles }
        let marked = profiles.map { profile in
            guard !profile.isIncluded, let index = ScanProfile.shippedNames.firstIndex(of: profile.name) else { return profile }
            // This migration predates the filename analysis setting.
            var shipped = ScanProfile.defaults[index].options
            shipped.export.filenameAnalysis = profile.options.export.filenameAnalysis
            guard profile.options == shipped else { return profile }
            return ScanProfile(id: profile.id, isIncluded: true, name: ScanProfile.defaults[index].name, options: profile.options)
        }
        save(marked); defaults.set(true, forKey: markedKey)
        return marked
    }
    /// Profiles saved by this version already offer the Documents profile; one the user deleted stays deleted.
    func save(_ profiles: [ScanProfile]) { if let data = try? JSONEncoder().encode(profiles) { defaults.set(data, forKey: key); defaults.set(true, forKey: Self.documentsProfileAddedKey) } }
    private static let documentsProfileAddedKey = "scan.profiles.documentsProfileAdded"
    var selectedProfileID: UUID? { get { defaults.string(forKey: selectedKey).flatMap(UUID.init(uuidString:)) } set { defaults.set(newValue?.uuidString, forKey: selectedKey) } }
}

nonisolated struct HardwareButtonSettings: Codable, Equatable, Sendable {
    /// New installations monitor supported scanner buttons by default. A
    /// saved `false` remains an explicit opt-out across launches.
    var enabled = true
    var launchAtLogin = false
    var defaultProfileID: UUID?
    var perScannerProfileIDs: [String: UUID] = [:]
    var perScannerDestinationBookmarks: [String: Data] = [:]
}

nonisolated struct HardwareButtonSettingsStore {
    private let defaults: UserDefaults
    private let key = "scan.hardwareButtonSettings.v1"

    init(defaults: UserDefaults) { self.defaults = defaults }

    func load() -> HardwareButtonSettings {
        guard let data = defaults.data(forKey: key),
              let settings = try? JSONDecoder().decode(HardwareButtonSettings.self, from: data)
        else { return HardwareButtonSettings() }
        return settings
    }

    func save(_ settings: HardwareButtonSettings) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: key)
    }

    func destination(for identity: ScannerIdentity, settings: HardwareButtonSettings) -> URL? {
        guard let data = settings.perScannerDestinationBookmarks[identity.id] else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        if stale, let refreshed = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
            var updated = settings
            updated.perScannerDestinationBookmarks[identity.id] = refreshed
            save(updated)
        }
        _ = url.startAccessingSecurityScopedResource()
        return url
    }

    func setDestination(_ url: URL, for identity: ScannerIdentity, settings: inout HardwareButtonSettings) throws {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        settings.perScannerDestinationBookmarks[identity.id] = try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        save(settings)
    }
}

/// Persists the default saving location across launches as a security-scoped
/// bookmark, so the sandboxed app keeps write access to a folder the user
/// chose. The plain path is kept too, for display and diagnostics.
nonisolated struct DestinationFolderStore {
    private let defaults: UserDefaults
    private let bookmarkKey = "scan.destinationBookmark"
    private let pathKey = "scan.destinationPath"

    init(defaults: UserDefaults) { self.defaults = defaults }

    static var defaultFolder: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Scans", isDirectory: true) }

    var savedPath: String? { defaults.string(forKey: pathKey) }

    /// Saves `url`; throws when no bookmark can be created, so callers can
    /// report that the choice will not survive a relaunch.
    func save(_ url: URL) throws {
        let data = try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        defaults.set(data, forKey: bookmarkKey)
        defaults.set(url.path, forKey: pathKey)
    }

    /// The saved folder with its security scope started, refreshing a stale bookmark.
    func restore() -> URL? {
        guard let data = defaults.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        _ = url.startAccessingSecurityScopedResource()
        if stale { try? save(url) }
        return url
    }

    func reset() {
        defaults.removeObject(forKey: bookmarkKey)
        defaults.removeObject(forKey: pathKey)
    }
}
