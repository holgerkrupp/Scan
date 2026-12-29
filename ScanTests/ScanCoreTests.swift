import AppKit
import ImageCaptureCore
import XCTest
@testable import Scan

@MainActor
final class ScanCoreTests: XCTestCase {
    func testAutomaticColorScansInColorAndKeepsColorOnlyWhereThereIsSome() throws {
        var options = ScanOptions()
        options.acquisition.colorMode = .automatic; options.acquisition.source = .adfFront
        XCTAssertEqual(options.forScanner.acquisition.colorMode, .color)
        let colorOnly = ScannerCapabilities(sources: [.adfFront], colorModes: [.color], resolutionsDPI: [300], supportsDuplex: false)
        XCTAssertTrue(colorOnly.supports(.automatic))
        XCTAssertNoThrow(try colorOnly.validate(options))
        XCTAssertFalse(ScannerCapabilities(sources: [.adfFront], colorModes: [.gray], resolutionsDPI: [300], supportsDuplex: false).supports(.automatic))

        func page(_ draw: (CGContext) -> Void) -> CGImage {
            let context = CGContext(data: nil, width: 1240, height: 1754, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 1240, height: 1754))
            draw(context)
            return context.makeImage()!
        }
        let text = page { context in
            context.setFillColor(CGColor(red: 0.2, green: 0.2, blue: 0.21, alpha: 1))
            context.fill(CGRect(x: 100, y: 300, width: 1000, height: 400))
        }
        // A small pale stamp is enough to keep the page in color.
        let stamp = page { context in
            context.setFillColor(CGColor(red: 0.75, green: 0.85, blue: 1, alpha: 1))
            context.fill(CGRect(x: 100, y: 300, width: 60, height: 60))
        }
        XCTAssertFalse(ScanImageProcessor.hasColor(text))
        XCTAssertTrue(ScanImageProcessor.hasColor(stamp))

        func processed(_ image: CGImage) throws -> CGImage {
            let data = NSMutableData()
            let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
            CGImageDestinationAddImage(destination, image, nil)
            XCTAssertTrue(CGImageDestinationFinalize(destination))
            let frame = PageFrame(pageIndex: 1, side: .front, pixelFormat: .jpeg, width: image.width, height: image.height, resolutionDPI: 150, data: data as Data)
            let result = try XCTUnwrap(ScanImageProcessor.process(frame, settings: ImageProcessingSettings(), outputDPI: 150, automaticColor: true))
            return try XCTUnwrap(NSImage(data: result.data)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        }
        XCTAssertEqual(try processed(text).colorSpace?.model, .monochrome)
        XCTAssertEqual(try processed(stamp).colorSpace?.model, .rgb)
    }

    func testSizePresetMappingIsDocumentedAndStable() {
        XCTAssertEqual(ScanFileSizePreset.small.documentedMapping.outputDPI, 150)
        XCTAssertEqual(ScanFileSizePreset.small.documentedMapping.colorMode, .gray)
        XCTAssertEqual(ScanFileSizePreset.balanced.documentedMapping.outputDPI, 200)
        XCTAssertEqual(ScanFileSizePreset.highQuality.documentedMapping.quality, 0.92)
        XCTAssertTrue(ScanFileSizePreset.lossless.documentedMapping.lossless)
        var options = ScanOptions(); options.applyPreset(.small)
        XCTAssertEqual(options.acquisition.colorMode, .gray); XCTAssertEqual(options.export.outputDPI, 150)
        options.acquisition.colorMode = .automatic; options.applyPreset(.highQuality)
        XCTAssertEqual(options.acquisition.colorMode, .automatic, "a preset must not switch automatic color off")
        XCTAssertEqual(options.export.outputDPI, 300)
        options.acquisition.colorMode = .lineart; options.applyPreset(.small)
        XCTAssertEqual(options.acquisition.colorMode, .lineart, "a preset must not turn Lineart into gray")
        XCTAssertEqual(options.export.outputDPI, 150)
    }

    /// The Fujitsu drivers list color, gray and lineart but not Automatic,
    /// which scans in color: selecting such a scanner must keep the mode (#57).
    func testSelectingAScannerKeepsAnAutomaticColorProfile() throws {
        let viewModel = try makeViewModel(discovery: StaticDiscovery([]))
        var profile = viewModel.selectedProfile
        profile.options.acquisition.colorMode = .automatic
        viewModel.updateProfile(profile)
        viewModel.selectedIdentity = usbIdentity(0x11a2)
        XCTAssertEqual(viewModel.capabilities?.colorModes.contains(.automatic), false)
        XCTAssertEqual(viewModel.selectedProfile.options.acquisition.colorMode, .automatic)
    }

    func testNewInstallationsStartWithTheDocumentsProfile() {
        let defaults = UserDefaults(suiteName: "DocumentsProfile-\(UUID().uuidString)")!
        let profiles = ScanProfileStore(defaults: defaults).load()
        XCTAssertEqual(profiles.first?.name, String(localized: "Documents (best quality)"))
        XCTAssertEqual(profiles.first?.isIncluded, true)
        XCTAssertEqual(profiles.first?.options.acquisition.colorMode, .automatic)
        XCTAssertEqual(profiles.first?.options.export.outputFormat, .searchablePDF)
        XCTAssertEqual(Set(profiles.first?.options.export.ocrLanguages ?? []), ["en-US", "de-DE", "fr-FR", "es-ES"], "the text of letters is not read as English only")
        XCTAssertEqual(ScanProfile.documentLanguages(preferred: ["de-DE"]), ["de-DE", "en-US", "fr-FR", "es-ES"])
        XCTAssertEqual(ScanProfile.documentLanguages(preferred: ["fr"]).first, "fr-FR")
        XCTAssertEqual(ScanProfile.documentLanguages(preferred: ["ja-JP"]), ["en-US", "de-DE", "fr-FR", "es-ES"])
        XCTAssertEqual(profiles.count, 4)
    }

    func testDocumentsProfileIsAddedOnceAndTheProfileInUseStaysSelected() throws {
        let defaults = UserDefaults(suiteName: "DocumentsProfile-\(UUID().uuidString)")!
        let mine = ScanProfile(name: "Mine", options: ScanOptions())
        defaults.set(try JSONEncoder().encode([mine]), forKey: "scan.profiles.v2")
        let store = ScanProfileStore(defaults: defaults)

        let first = store.load()
        XCTAssertEqual(first.map(\.name), [ScanProfile.documents.name, "Mine"])
        XCTAssertEqual(first.map(\.isIncluded), [true, false])
        XCTAssertEqual(first[1].id, mine.id)
        XCTAssertEqual(store.selectedProfileID, mine.id, "the first profile was in use and stays selected")

        store.save([mine])
        XCTAssertEqual(store.load().map(\.name), ["Mine"], "a deleted Documents profile is not added again")
    }

    func testCapabilityFilteringRejectsUnsupportedOptions() {
        let capabilities = ScannerCapabilities(sources: [.adfFront], colorModes: [.gray], resolutionsDPI: [200], outputFormats: [.png], supportsDuplex: false)
        var options = ScanOptions(acquisition: AcquisitionSettings(source: .adfDuplex, colorMode: .color, resolutionDPI: 300))
        XCTAssertThrowsError(try capabilities.validate(options))
        options.acquisition = AcquisitionSettings(source: .adfFront, colorMode: .gray, resolutionDPI: 200); options.export.outputFormat = .pdf
        XCTAssertThrowsError(try capabilities.validate(options))
    }

    func testCapabilitiesCanConstrainResolutionBySource() throws {
        let capabilities = ScannerCapabilities(
            sources: [.flatbed, .adfFront],
            colorModes: [.color],
            resolutionsDPI: [150, 300, 600],
            resolutionsBySource: [.flatbed: [150, 300, 600], .adfFront: [150, 300]],
            supportsDuplex: false
        )
        var options = ScanOptions(acquisition: AcquisitionSettings(source: .flatbed, colorMode: .color, resolutionDPI: 600))
        XCTAssertNoThrow(try capabilities.validate(options))
        options.acquisition.source = .adfFront
        XCTAssertThrowsError(try capabilities.validate(options))
    }

    func testImageCaptureProgressIsNormalizedFromPercentage() {
        XCTAssertEqual(ImageCaptureScannerDevice.normalizedProgress(0), 0)
        XCTAssertEqual(ImageCaptureScannerDevice.normalizedProgress(57), 0.57)
        XCTAssertEqual(ImageCaptureScannerDevice.normalizedProgress(150), 1)
        XCTAssertEqual(ImageCaptureScannerDevice.normalizedProgress(-1), 0)
    }

    func testImageCaptureFallsBackToSelectedUnitWhenDriverReportsNone() {
        XCTAssertEqual(ImageCaptureScannerDevice.functionalUnitTypes(available: [], selected: .flatbed), [.flatbed])
        let reported = [NSNumber(value: ICScannerFunctionalUnitType.flatbed.rawValue), NSNumber(value: ICScannerFunctionalUnitType.documentFeeder.rawValue)]
        XCTAssertEqual(ImageCaptureScannerDevice.functionalUnitTypes(available: reported, selected: .flatbed), [.flatbed, .documentFeeder])
    }

    func testProfilesSavedEarlierAreMarkedShippedOnlyWhenUnchanged() throws {
        let defaults = UserDefaults(suiteName: "ShippedProfiles-\(UUID().uuidString)")!
        let untouched = ScanProfile(name: "Duplex searchable PDF", options: ScanProfile.defaults[2].options)
        var tuned = ScanProfile(name: "Single-sided JPEG", options: ScanProfile.defaults[3].options)
        tuned.options.acquisition.resolutionDPI = 600
        let mine = ScanProfile(name: "Mine", options: ScanOptions())
        var saved = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode([untouched, tuned, mine])) as? [[String: Any]])
        for index in saved.indices { saved[index].removeValue(forKey: "isIncluded") }
        defaults.set(try JSONSerialization.data(withJSONObject: saved), forKey: "scan.profiles.v2")

        let loaded = ScanProfileStore(defaults: defaults).load()
        let marked = try XCTUnwrap(loaded.first { $0.id == untouched.id })
        XCTAssertTrue(marked.isIncluded)
        XCTAssertEqual(marked.name, ScanProfile.defaults[2].name, "the shipped name follows the Mac's language")
        XCTAssertEqual(loaded.first { $0.id == tuned.id }?.isIncluded, false, "a shipped profile the user changed stays theirs")
        XCTAssertEqual(loaded.first { $0.id == tuned.id }?.name, "Single-sided JPEG")
        XCTAssertEqual(loaded.first { $0.id == mine.id }?.isIncluded, false)
    }

    func testProfilePersistenceRoundTrip() {
        let defaults = UserDefaults(suiteName: "ScanCoreTests-\(UUID().uuidString)")!
        var store = ScanProfileStore(defaults: defaults); var profile = ScanProfile.defaults[0]; profile.name = "Test profile"; profile.options.processing.paperCleanup = 0.65; store.save([profile]); store.selectedProfileID = profile.id
        XCTAssertEqual(store.load().first?.name, "Test profile"); XCTAssertEqual(store.load().first?.options.processing.paperCleanup, 0.65); XCTAssertEqual(store.selectedProfileID, profile.id)
    }

    func testHardwareButtonSettingsPersistenceKeepsGlobalAndPerScannerOverrides() {
        let defaults = UserDefaults(suiteName: "ScanHardwareSettingsTests-\(UUID().uuidString)")!
        let store = HardwareButtonSettingsStore(defaults: defaults)
        let identity = ScannerIdentity(name: "S1500", manufacturer: "Fujitsu", model: "S1500", serialNumber: "S1", connectionKind: .usb, usbDeviceID: USBDeviceID(vendorID: 0x04c5, productID: 0x11a2), locationID: 1)
        let profileID = UUID()
        var settings = HardwareButtonSettings(enabled: true, launchAtLogin: true, defaultProfileID: profileID, perScannerProfileIDs: [identity.id: UUID()], perScannerDestinationBookmarks: [identity.id: Data([1, 2, 3])])
        store.save(settings)

        let loaded = store.load()
        XCTAssertEqual(loaded, settings)
        XCTAssertEqual(loaded.defaultProfileID, profileID)
        XCTAssertEqual(loaded.perScannerProfileIDs[identity.id], settings.perScannerProfileIDs[identity.id])
        XCTAssertEqual(loaded.perScannerDestinationBookmarks[identity.id], Data([1, 2, 3]))

        settings.enabled = false
        store.save(settings)
        XCTAssertFalse(store.load().enabled)
    }

    func testHardwareButtonSettingsDefaultToOptOutOnlyWhenExplicitlyDisabled() {
        let defaults = UserDefaults(suiteName: "ScanHardwareDefaultTests-\(UUID().uuidString)")!
        let store = HardwareButtonSettingsStore(defaults: defaults)

        XCTAssertTrue(store.load().enabled)

        var settings = store.load()
        settings.enabled = false
        store.save(settings)
        XCTAssertFalse(store.load().enabled)
    }

    func testNativeBackendsExposeButtonCapabilityStates() {
        let s1500 = ScannerIdentity(name: "ScanSnap S1500", manufacturer: "Fujitsu", model: "S1500", serialNumber: nil, connectionKind: .usb, usbDeviceID: USBDeviceID(vendorID: 0x04c5, productID: 0x11a2), locationID: 1)
        let ix500 = ScannerIdentity(name: "ScanSnap iX500", manufacturer: "Fujitsu", model: "iX500", serialNumber: nil, connectionKind: .usb, usbDeviceID: USBDeviceID(vendorID: 0x04c5, productID: 0x132b), locationID: 2)
        let ix1500 = ScannerIdentity(name: "ScanSnap iX1500", manufacturer: "Fujitsu", model: "iX1500", serialNumber: nil, connectionKind: .usb, usbDeviceID: USBDeviceID(vendorID: 0x04c5, productID: 0x159f), locationID: 3)
        let s300 = ScannerIdentity(name: "ScanSnap S300", manufacturer: "Fujitsu", model: "S300", serialNumber: nil, connectionKind: .usb, usbDeviceID: USBDeviceID(vendorID: 0x04c5, productID: 0x1156), locationID: 4)

        let s1500Device = FujitsuScanSnapS1500Driver().makeDevice(identity: s1500, transport: nil) as! ScannerHardwareEventSource
        let ix500Device = FujitsuScanSnapIX500Driver().makeDevice(identity: ix500, transport: nil) as! ScannerHardwareEventSource
        let ix1500Device = FujitsuScanSnapIX1500Driver().makeDevice(identity: ix1500, transport: nil) as! ScannerHardwareEventSource
        let s300Device = FujitsuScanSnapS300Driver(firmwareProvider: { nil }).makeDevice(identity: s300, transport: nil) as! ScannerHardwareEventSource

        XCTAssertEqual(s1500Device.hardwareEventCapabilities.scanButton, .supportedValidated)
        XCTAssertEqual(ix500Device.hardwareEventCapabilities.scanButton, .supportedValidated)
        XCTAssertEqual(ix1500Device.hardwareEventCapabilities.scanButton, .supportedUnvalidated)
        XCTAssertTrue(s1500Device.hardwareEventCapabilities.supportsOneTouchScanning)
        XCTAssertEqual(s300Device.hardwareEventCapabilities.scanButton, .supportedUnvalidated)
        XCTAssertFalse(s300Device.hardwareEventCapabilities.supportsOneTouchScanning)
    }

    func testHardwareButtonMonitoringRestartsAfterAScan() async throws {
        let scanner = ScannerIdentity(name: "Button Scanner", manufacturer: "Fujitsu", model: "iX500", serialNumber: nil, connectionKind: .imageCapture, usbDeviceID: USBDeviceID(vendorID: 0x04c5, productID: 0x132b), locationID: 1, persistentID: "button-scanner")
        let driver = ButtonMonitoringDriver()
        let viewModel = try makeViewModel(discovery: StaticDiscovery([scanner]), registry: ScannerDriverRegistry(drivers: [driver]))
        // Set directly so the test neither persists the setting nor changes the app's activation policy.
        viewModel.hardwareButtonSettings.enabled = true
        viewModel.selectedIdentity = scanner
        await viewModel.startScan()
        XCTAssertFalse(viewModel.isScanning)
        try await waitUntil { driver.observationStartCount == 1 }
    }

    func testHardwareButtonMonitoringSkipsNetworkImageCaptureScanners() async throws {
        let networkScanner = ScannerIdentity(name: "Network MFP", manufacturer: "ICTransportTypeTCPIP", model: "AltaLink", serialNumber: nil, connectionKind: .imageCapture, usbDeviceID: nil, locationID: nil, persistentID: "network-mfp")
        let driver = ButtonMonitoringDriver()
        let viewModel = try makeViewModel(discovery: StaticDiscovery([networkScanner]), registry: ScannerDriverRegistry(drivers: [driver]))
        viewModel.hardwareButtonSettings.enabled = true
        await viewModel.refreshDevices()
        XCTAssertEqual(viewModel.selectedIdentity, networkScanner)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(driver.observedIdentityIDs, [], "A network scanner may not be opened in the background.")
    }

    func testHardwareButtonMonitoringFallsBackToALocalScanner() async throws {
        let networkScanner = ScannerIdentity(name: "Network MFP", manufacturer: "ICTransportTypeTCPIP", model: "AltaLink", serialNumber: nil, connectionKind: .imageCapture, usbDeviceID: nil, locationID: nil, persistentID: "network-mfp")
        let usbScanner = ScannerIdentity(name: "USB Scanner", manufacturer: "ICTransportTypeUSB", model: "Perfection 3170", serialNumber: nil, connectionKind: .imageCapture, usbDeviceID: USBDeviceID(vendorID: 0x04b8, productID: 0x0116), locationID: 2, persistentID: "usb-scanner")
        let driver = ButtonMonitoringDriver()
        let viewModel = try makeViewModel(discovery: StaticDiscovery([networkScanner, usbScanner]), registry: ScannerDriverRegistry(drivers: [driver]))
        viewModel.hardwareButtonSettings.enabled = true
        await viewModel.refreshDevices()
        XCTAssertEqual(viewModel.selectedIdentity, networkScanner, "Scanning from the network scanner stays possible.")
        try await waitUntil { driver.observedIdentityIDs == [usbScanner.id] }
    }

    func testBlankPageDetectionAndJPEGDownsampling() throws {
        let blank = try makeFrame(pageIndex: 1, blank: true, width: 600, height: 800)
        let printed = try makeFrame(pageIndex: 2, blank: false, width: 600, height: 800)
        guard let image = NSImage(data: printed.data)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return XCTFail("image") }
        XCTAssertTrue(ScanImageProcessor.isBlank(try XCTUnwrap(NSImage(data: blank.data)?.cgImage(forProposedRect: nil, context: nil, hints: nil))))
        XCTAssertFalse(ScanImageProcessor.isBlank(image))
        let settings = ImageProcessingSettings(); let downsampled = try XCTUnwrap(ScanImageProcessor.process(printed, settings: settings, outputDPI: 150))
        XCTAssertEqual(downsampled.width, 300); XCTAssertEqual(downsampled.height, 400); XCTAssertEqual(downsampled.resolutionDPI, 150)
    }

    func testPaperCleanupSuppressesNearWhiteShadowsWithoutLiftingBlack() throws {
        let source = try makeTwoToneImage(light: 230, dark: 0)
        let cleaned = try XCTUnwrap(ScanImageProcessor.applyPaperCleanup(source, amount: 1))
        let pixels = try rgbaPixels(from: cleaned)
        XCTAssertGreaterThanOrEqual(pixels[0], 250)
        XCTAssertEqual(pixels[4], 0)
    }

    func testLegacyProcessingSettingsDecodeWithPaperCleanupOff() throws {
        let json = Data(#"{"removeBlankPages":true,"autoCrop":true,"deskew":false,"autoRotate":false,"rotation":0}"#.utf8)
        let settings = try JSONDecoder().decode(ImageProcessingSettings.self, from: json)
        XCTAssertTrue(settings.removeBlankPages)
        XCTAssertEqual(settings.paperCleanup, 0)
    }

    func testLineartPagesAreStoredAsOneBitImagesInPDFs() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ScanTests-\(UUID().uuidString)"); defer { try? FileManager.default.removeItem(at: folder) }
        var lineart = try makeFrame(pageIndex: 1, blank: false); lineart.isLineart = true
        let gray = try makeFrame(pageIndex: 2, blank: false)
        // 100 dpi rescales the page, so the 1-bit copy has softened edges and a width that is not a whole number of bytes.
        let options = ScanOptions(export: ExportSettings(outputFormat: .pdf, sizePreset: .custom, outputDPI: 100, exportMode: .combinedPDF, filenameTemplate: "Fixed"))
        let result = try await ScanOutputWriter(nameSuggester: nil).write(frames: [lineart, gray], options: options, destinationFolder: folder)
        let document = try XCTUnwrap(CGPDFDocument(result.outputURLs[0] as CFURL))
        XCTAssertEqual(try imageBitsPerComponent(XCTUnwrap(document.page(at: 1))), 1)
        XCTAssertEqual(try imageBitsPerComponent(XCTUnwrap(document.page(at: 2))), 8, "other pages keep their tones")
    }

    func testBilevelKeepsBlackAndWhiteTheRightWayRound() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 13, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.setFillColor(gray: 0.9, alpha: 1); context.fill(CGRect(x: 0, y: 0, width: 13, height: 4))
        context.setFillColor(gray: 0.1, alpha: 1); context.fill(CGRect(x: 9, y: 0, width: 4, height: 4))
        let bilevel = try XCTUnwrap(ScanImageProcessor.bilevel(XCTUnwrap(context.makeImage())))
        XCTAssertEqual(bilevel.bitsPerPixel, 1)
        let bits = try XCTUnwrap(bilevel.dataProvider?.data as Data?)
        XCTAssertEqual([UInt8](bits.prefix(2)), [0b1111_1111, 0b1000_0000])
    }

    private func imageBitsPerComponent(_ page: CGPDFPage) throws -> Int {
        var resources: CGPDFDictionaryRef?, objects: CGPDFDictionaryRef?
        let dictionary = try XCTUnwrap(page.dictionary)
        XCTAssertTrue(CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources))
        XCTAssertTrue(CGPDFDictionaryGetDictionary(try XCTUnwrap(resources), "XObject", &objects))
        var bits = 0
        CGPDFDictionaryApplyBlock(try XCTUnwrap(objects), { _, object, info in
            var stream: CGPDFStreamRef?, value: CGPDFInteger = 0
            if CGPDFObjectGetValue(object, .stream, &stream), let stream, let dictionary = CGPDFStreamGetDictionary(stream), CGPDFDictionaryGetInteger(dictionary, "BitsPerComponent", &value) {
                info?.assumingMemoryBound(to: Int.self).pointee = value
            }
            return true
        }, &bits)
        return bits
    }

    func testPDFPageCountBlankRemovalAndUniqueFilenames() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ScanTests-\(UUID().uuidString)"); defer { try? FileManager.default.removeItem(at: folder) }
        let frames = [try makeFrame(pageIndex: 1, blank: false), try makeFrame(pageIndex: 2, blank: true), try makeFrame(pageIndex: 3, blank: false)]
        var options = ScanOptions(acquisition: AcquisitionSettings(source: .adfFront, colorMode: .color, resolutionDPI: 300), processing: ImageProcessingSettings(removeBlankPages: true), export: ExportSettings(outputFormat: .pdf, sizePreset: .custom, outputDPI: 150, exportMode: .combinedPDF, filenameTemplate: "Fixed"))
        let writer = ScanOutputWriter(); let first = try await writer.write(frames: frames, options: options, destinationFolder: folder); XCTAssertEqual(first.pagesScanned, 2); XCTAssertEqual(first.outputURLs.count, 1); XCTAssertEqual(CGPDFDocument(first.outputURLs[0] as CFURL)?.numberOfPages, 2)
        options.export.exportMode = .separateFiles; let second = try await writer.write(frames: [frames[0]], options: options, destinationFolder: folder); XCTAssertEqual(second.outputURLs.count, 1); XCTAssertNotEqual(first.outputURLs[0].lastPathComponent, second.outputURLs[0].lastPathComponent)
    }

    /// The finished files of a document take the place of its saved ones; a
    /// name that did not change keeps the place, also next to another document.
    func testFinishedFilesReplaceTheSavedOnes() throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent("FinishedFiles-\(UUID().uuidString)", isDirectory: true)
        let staging = folder.appendingPathComponent(".staging", isDirectory: true)
        try manager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }
        func file(_ url: URL, _ text: String) throws -> URL { try Data(text.utf8).write(to: url); return url }
        _ = try file(folder.appendingPathComponent("Letter.pdf"), "other document")
        let saved = [try file(folder.appendingPathComponent("Letter-2.pdf"), "saved"), try file(folder.appendingPathComponent("Scan.pdf"), "saved")]
        let finished = [try file(staging.appendingPathComponent("Letter.pdf"), "finished 1"), try file(staging.appendingPathComponent("Invoice.pdf"), "finished 2")]

        var result = saved
        try ScanOutputWriter().replace(&result, with: finished, staging: staging, destination: folder)

        XCTAssertEqual(result.map(\.lastPathComponent), ["Letter-2.pdf", "Invoice.pdf"])
        XCTAssertEqual(try String(contentsOf: result[0], encoding: .utf8), "finished 1")
        XCTAssertEqual(try String(contentsOf: result[1], encoding: .utf8), "finished 2")
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("Letter.pdf"), encoding: .utf8), "other document")
        XCTAssertFalse(manager.fileExists(atPath: saved[1].path))

        // A second batch named like the first: its files are numbered after those already there.
        var second = [try file(folder.appendingPathComponent("Scan-2.pdf"), "saved"), try file(folder.appendingPathComponent("Scan-3.pdf"), "saved")]
        let renamed = [try file(staging.appendingPathComponent("Invoice.pdf"), "page 1"), try file(staging.appendingPathComponent("Invoice-2.pdf"), "page 2")]
        try ScanOutputWriter().replace(&second, with: renamed, staging: staging, destination: folder)
        XCTAssertEqual(second.map(\.lastPathComponent), ["Invoice-2.pdf", "Invoice-3.pdf"])
    }

    func testNestedExportRejectsSymlinksAndNumbersWithinFolders() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? manager.removeItem(at: root) }
        let destination = root.appending(path: "Scans")
        let writer = ScanOutputWriter()
        let frames = [try makeFrame(pageIndex: 1, blank: false)]
        var options = ScanOptions(export: ExportSettings(filenameTemplate: "/Archive//Bills/Letter/"))
        for filename in ["Letter.pdf", "Letter-2.pdf"] {
            let result = try await writer.write(frames: frames, options: options, destinationFolder: destination)
            XCTAssertEqual(result.outputURLs.first, destination.appending(path: "Archive/Bills/" + filename))
        }
        let missing = root.appending(path: "Missing.png")
        try manager.createSymbolicLink(at: destination.appending(path: "Archive/Bills/001.png"), withDestinationURL: missing)
        options.export.outputFormat = .png
        options.export.filenameTemplate = "Archive/Bills/{page}"
        let image = try await writer.write(frames: frames, options: options, destinationFolder: destination)
        XCTAssertEqual(image.outputURLs, [destination.appending(path: "Archive/Bills/001-2.png")])
        XCTAssertFalse(manager.fileExists(atPath: missing.path))

        try manager.createSymbolicLink(at: destination.appending(path: "Archive/Link"), withDestinationURL: root)
        options.export.filenameTemplate = "Archive/Link/Outside/Letter"
        do {
            _ = try await writer.write(frames: frames, options: options, destinationFolder: destination)
            XCTFail("Should reject a symbolic link in the folder path")
        } catch ScannerError.outputFailed { }
        XCTAssertFalse(manager.fileExists(atPath: root.appending(path: "Outside").path))
    }

    func testPartialReplacementKeepsCorrectURLsAndScopesNumberingToEachFolder() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? manager.removeItem(at: root) }
        let staging = root.appending(path: "Staging")
        func file(_ path: String) throws -> URL {
            let url = root.appending(path: path)
            try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(path.utf8).write(to: url)
            return url
        }
        var outputs = try ["Scan.pdf", "Scan-2.pdf", "Scan-3.pdf"].map(file)
        let finished = try ["Staging/A/Bill.pdf", "Staging/B/Bill-2.pdf", "Staging/C/Letter.pdf"].map(file)
        _ = try file("C")
        XCTAssertThrowsError(try ScanOutputWriter().replace(&outputs, with: finished, staging: staging, destination: root))
        XCTAssertEqual(outputs, ["A/Bill.pdf", "B/Bill-2.pdf", "Scan-3.pdf"].map { root.appending(path: $0) })
        XCTAssertEqual(try outputs.map { try String(contentsOf: $0, encoding: .utf8) },
                       ["Staging/A/Bill.pdf", "Staging/B/Bill-2.pdf", "Scan-3.pdf"])
    }

    func testPagesAreGroupedBySheet() {
        let sides: [PageSide] = [.front, .back, .front, .front, .back, .back]
        XCTAssertEqual(ScanOutputWriter.sheets(Array(sides.indices), side: { sides[$0] }), [[0, 1], [2], [3, 4], [5]])
    }

    func testOneFilePerSheetKeepsEachSheetsSidesTogether() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ScanTests-\(UUID().uuidString)"); defer { try? FileManager.default.removeItem(at: folder) }
        let sides: [PageSide] = [.front, .back, .front, .front, .back]
        let frames = try sides.enumerated().map { index, side in
            let frame = try makeFrame(pageIndex: index + 1, blank: false)
            return PageFrame(pageIndex: frame.pageIndex, side: side, pixelFormat: frame.pixelFormat, width: frame.width, height: frame.height, resolutionDPI: frame.resolutionDPI, data: frame.data)
        }
        let options = ScanOptions(export: ExportSettings(outputFormat: .pdf, exportMode: .separateSheets, filenameTemplate: "Sheet-{page}-{side}"))
        let result = try await ScanOutputWriter(nameSuggester: nil).write(frames: frames, options: options, destinationFolder: folder)
        XCTAssertEqual(result.pagesScanned, 5)
        XCTAssertEqual(result.outputURLs.map(\.lastPathComponent), ["Sheet-001-all.pdf", "Sheet-002-front.pdf", "Sheet-003-all.pdf"])
        XCTAssertEqual(result.outputURLs.map { CGPDFDocument($0 as CFURL)?.numberOfPages }, [2, 1, 2])
    }

    func testCompositeDiscoveryDeduplicatesNativeS1500InFavorOfNative() async {
        let native = ScannerIdentity(name: "Native S1500", manufacturer: "Fujitsu", model: "S1500", serialNumber: "S1", connectionKind: .usb, usbDeviceID: USBDeviceID(vendorID: 0x04c5, productID: 0x11a2), locationID: 7)
        let imageCaptureDuplicate = ScannerIdentity(name: "Image Capture S1500", manufacturer: "macOS", model: "S1500", serialNumber: "S1", connectionKind: .imageCapture, usbDeviceID: native.usbDeviceID, locationID: 7, persistentID: "ic-s1")
        let other = ScannerIdentity(name: "Other Scanner", manufacturer: "Example", model: "Flatbed", serialNumber: "O1", connectionKind: .imageCapture, usbDeviceID: nil, locationID: nil, persistentID: "ic-o1")
        let result = await CompositeScannerDiscovery(native: StaticDiscovery([native]), imageCapture: StaticDiscovery([imageCaptureDuplicate, other])).discover()
        XCTAssertEqual(result.count, 2); XCTAssertTrue(result.contains(native)); XCTAssertFalse(result.contains(imageCaptureDuplicate)); XCTAssertTrue(result.contains(other))
    }

    func testDiscoveryChangesTriggerOneCoalescedAutomaticRefresh() async throws {
        let scanner = ScannerIdentity(name: "Hot-plugged S1500", manufacturer: "Fujitsu", model: "S1500", serialNumber: "H1", connectionKind: .usb, usbDeviceID: USBDeviceID(vendorID: 0x04c5, productID: 0x11a2), locationID: 3)
        let discovery = ObservableDiscovery()
        let viewModel = try makeViewModel(discovery: discovery)
        discovery.identities = [scanner]
        discovery.simulateChange(); discovery.simulateChange()
        try await waitUntil { viewModel.discoveredIdentities == [scanner] && !viewModel.isRefreshing }
        XCTAssertEqual(viewModel.selectedIdentity, scanner); XCTAssertEqual(viewModel.status, .idle); XCTAssertEqual(discovery.discoverCount, 1)
    }

    func testDiscoveryKeepsLookingQuietlyUntilAScannerIsFound() async throws {
        let scanner = ScannerIdentity(name: "Attached S1500", manufacturer: "Fujitsu", model: "S1500", serialNumber: "A1", connectionKind: .usb, usbDeviceID: USBDeviceID(vendorID: 0x04c5, productID: 0x11a2), locationID: 4)
        let discovery = ObservableDiscovery()
        let viewModel = try makeViewModel(discovery: discovery, discoveryRetryDelay: .milliseconds(20))
        await viewModel.refreshDevices()
        try await waitUntil { discovery.discoverCount >= 3 }
        XCTAssertEqual(viewModel.activityLog.filter { $0.contains("Discovered") }.count, 1, "searching again adds nothing to the log while nothing changes")

        discovery.identities = [scanner]
        try await waitUntil { viewModel.discoveredIdentities == [scanner] && !viewModel.isRefreshing }
        XCTAssertEqual(viewModel.selectedIdentity, scanner)
        XCTAssertEqual(viewModel.status, .idle)
        let count = discovery.discoverCount
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(discovery.discoverCount, count, "the search stops once a scanner is known")
    }

    func testAutomaticRefreshWaitsForRunningScanAndKeepsUnreadError() async throws {
        let scanner = ScannerIdentity(name: "Attached S1500", manufacturer: "Fujitsu", model: "S1500", serialNumber: "A1", connectionKind: .usb, usbDeviceID: USBDeviceID(vendorID: 0x04c5, productID: 0x11a2), locationID: 4)
        let discovery = ObservableDiscovery(identities: [scanner])
        let viewModel = try makeViewModel(discovery: discovery)
        await viewModel.refreshDevices()
        viewModel.isScanning = true
        discovery.simulateChange()
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(discovery.discoverCount, 1, "No refresh may run while a scan is in progress.")
        viewModel.status = .error("Paper jam"); viewModel.isScanning = false
        try await waitUntil { discovery.discoverCount == 2 && !viewModel.isRefreshing }
        XCTAssertEqual(viewModel.selectedIdentity, scanner); XCTAssertEqual(viewModel.status, .error("Paper jam"))
    }

    func testLegacyScanSnapUSBModelsAreClaimedByTheNativeDrivers() {
        let legacyDriver = FujitsuScanSnapS1500Driver()
        let expected: Set<USBDeviceID> = [
            USBDeviceID(vendorID: 0x04c5, productID: 0x1096),
            USBDeviceID(vendorID: 0x04c5, productID: 0x10e6),
            USBDeviceID(vendorID: 0x04c5, productID: 0x10f2),
            USBDeviceID(vendorID: 0x04c5, productID: 0x10fe),
            USBDeviceID(vendorID: 0x04c5, productID: 0x1135),
            USBDeviceID(vendorID: 0x04c5, productID: 0x1155),
            USBDeviceID(vendorID: 0x04c5, productID: 0x116f),
            USBDeviceID(vendorID: 0x04c5, productID: 0x11a2)
        ]
        XCTAssertEqual(legacyDriver.supportedUSBDeviceIDs, expected)

        let s510 = ScannerIdentity(name: "ScanSnap S510M", manufacturer: "Fujitsu", model: "S510M", serialNumber: nil, connectionKind: .usb, usbDeviceID: USBDeviceID(vendorID: 0x04c5, productID: 0x116f), locationID: 1)
        XCTAssertEqual(legacyDriver.makeDevice(identity: s510, transport: nil).capabilities.resolutionsDPI, [150, 200, 300, 600])
        let s1500 = ScannerIdentity(name: "ScanSnap S1500", manufacturer: "Fujitsu", model: "S1500", serialNumber: nil, connectionKind: .usb, usbDeviceID: USBDeviceID(vendorID: 0x04c5, productID: 0x11a2), locationID: 1)
        XCTAssertEqual(legacyDriver.makeDevice(identity: s1500, transport: nil).capabilities.resolutionsDPI, [150, 200, 300, 400, 600])

        // The iX500 has its own driver and hardware-validated profile.
        let ix500 = ScannerIdentity(name: "ScanSnap iX500", manufacturer: "Fujitsu", model: "iX500", serialNumber: nil, connectionKind: .usb, usbDeviceID: USBDeviceID(vendorID: 0x04c5, productID: 0x132b), locationID: 1)
        XCTAssertFalse(legacyDriver.canDrive(ix500))
        XCTAssertTrue(ScannerDriverRegistry.live.driver(for: ix500) is FujitsuScanSnapIX500Driver)
        let device = FujitsuScanSnapIX500Driver().makeDevice(identity: ix500, transport: nil)
        XCTAssertEqual(device.capabilities.resolutionsDPI, [150, 200, 300, 600])
        XCTAssertTrue(device.capabilities.supportsDuplex)

        // The iX1500 and iX1600 share their own profile so they cannot pick
        // up the iX500-only command quirks by accident.
        let ix1500 = ScannerIdentity(name: "ScanSnap iX1500", manufacturer: "Fujitsu", model: "iX1500", serialNumber: nil, connectionKind: .usb, usbDeviceID: USBDeviceID(vendorID: 0x04c5, productID: 0x159f), locationID: 2)
        XCTAssertFalse(legacyDriver.canDrive(ix1500))
        XCTAssertTrue(ScannerDriverRegistry.live.driver(for: ix1500) is FujitsuScanSnapIX1500Driver)
        XCTAssertEqual(FujitsuScanSnapIX1500Driver().makeDevice(identity: ix1500, transport: nil).capabilities.resolutionsDPI, [150, 200, 300, 400, 600])
        let ix1600 = ScannerIdentity(name: "ScanSnap iX1600", manufacturer: "Fujitsu", model: "iX1600", serialNumber: nil, connectionKind: .usb, usbDeviceID: USBDeviceID(vendorID: 0x04c5, productID: 0x1632), locationID: 3)
        XCTAssertFalse(legacyDriver.canDrive(ix1600))
        XCTAssertTrue(ScannerDriverRegistry.live.driver(for: ix1600) is FujitsuScanSnapIX1600Driver)
        XCTAssertEqual(FujitsuScanSnapIX1600Driver().makeDevice(identity: ix1600, transport: nil).capabilities, FujitsuScanSnapIX1500Driver().makeDevice(identity: ix1500, transport: nil).capabilities)
    }

    func testEpjitsuDriverClaimsOnlyTheDirectUSBModels() {
        let driver = EpjitsuScanSnapDriver(firmwareProvider: { nil })
        XCTAssertEqual(driver.supportedUSBDeviceIDs, Set(EpjitsuScanSnapModelProfile.all.flatMap(\.usbDeviceIDs)))

        let identity = ScannerIdentity(
            name: "ScanSnap S300",
            manufacturer: "Fujitsu",
            model: "S300",
            serialNumber: nil,
            connectionKind: .usb,
            usbDeviceID: USBDeviceID(vendorID: 0x04c5, productID: 0x1156),
            locationID: 1
        )
        let device = driver.makeDevice(identity: identity, transport: nil)
        XCTAssertEqual(device.capabilities.colorModes, [.color, .gray, .lineart])
        XCTAssertEqual(device.capabilities.resolutionsDPI, [150, 200, 300, 600])
        XCTAssertTrue(device.capabilities.supportsDuplex)
        XCTAssertNotNil(device.capabilities.unsupportedReason)
    }

    func testEpjitsuRegistryRoutesAllClaimedModelsAndNeverSCSIOverUSB() {
        let expected: [(UInt16, EpjitsuScanSnapModelProfile)] = [
            (0x1156, .s300), (0x117f, .s300M), (0x11ed, .s1300), (0x128d, .s1300i)
        ]
        for (productID, profile) in expected {
            let identity = usbIdentity(productID)
            let driver = ScannerDriverRegistry.live.driver(for: identity)
            XCTAssertTrue(driver is EpjitsuScanSnapDriver, profile.name)
            XCTAssertEqual((driver?.makeDevice(identity: identity, transport: nil) as? EpjitsuScanSnapDevice)?.profile, profile)
            XCTAssertFalse(FujitsuScanSnapS1500Driver().canDrive(identity), profile.name)
            XCTAssertFalse(FujitsuScanSnapIX500Driver().canDrive(identity), profile.name)
        }
    }

    func testEpjitsuProfilesKeepFirmwareNamesAndIndependentBookmarkKeys() {
        XCTAssertEqual(EpjitsuScanSnapModelProfile.s300.expectedFirmwareFileNames, ["300_0C00.nal"])
        XCTAssertEqual(EpjitsuScanSnapModelProfile.s300M.expectedFirmwareFileNames, ["300M_0C00.nal"])
        XCTAssertEqual(EpjitsuScanSnapModelProfile.s1300.expectedFirmwareFileNames, ["1300_0C26.nal"])
        XCTAssertEqual(EpjitsuScanSnapModelProfile.s1300i.expectedFirmwareFileNames, ["1300i_0D12.nal"])

        let keys = Set(EpjitsuScanSnapModelProfile.all.map(\.firmwareBookmarkKey))
        XCTAssertEqual(keys.count, EpjitsuScanSnapModelProfile.all.count)
        XCTAssertFalse(keys.contains(EpjitsuScanSnapFirmwareStore.legacyS300BookmarkKey))
    }

    func testEpjitsuFirmwareSelectionRejectsAnotherModelsFilename() {
        let store = EpjitsuScanSnapFirmwareStore(profile: .s1300i, defaults: UserDefaults(suiteName: "EpjitsuFirmware-\(UUID().uuidString)")!)
        XCTAssertThrowsError(try store.saveFirmware(at: URL(fileURLWithPath: "/tmp/1300_0C26.nal"))) { error in
            XCTAssertTrue(error.localizedDescription.contains("S1300i"))
            XCTAssertTrue(error.localizedDescription.contains("1300i_0D12.nal"))
        }
    }

    func testEpjitsuFirmwareBookmarksAreModelSpecificAndMigrateTheOldS300Key() throws {
        let suiteName = "EpjitsuFirmwarePersistence-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("EpjitsuFirmware-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s300URL = folder.appendingPathComponent("300_0C00.nal")
        let s1300iURL = folder.appendingPathComponent("1300i_0D12.nal")
        let container = Data(repeating: 0x5a, count: 0x100 + EpjitsuCommandEngine.firmwarePayloadLength)
        try container.write(to: s300URL)
        try container.write(to: s1300iURL)

        // The old global bookmark remains usable only by the matching S300
        // profile and is copied to its new per-model key on first read.
        let oldBookmark = try s300URL.bookmarkData(options: [.withSecurityScope])
        defaults.set(oldBookmark, forKey: EpjitsuScanSnapFirmwareStore.legacyS300BookmarkKey)
        let s300Store = EpjitsuScanSnapFirmwareStore(profile: .s300, defaults: defaults)
        XCTAssertEqual(s300Store.selectedFilename, "300_0C00.nal")
        XCTAssertNotNil(defaults.data(forKey: EpjitsuScanSnapModelProfile.s300.firmwareBookmarkKey))

        let s1300iStore = EpjitsuScanSnapFirmwareStore(profile: .s1300i, defaults: defaults)
        XCTAssertNil(s1300iStore.selectedFilename, "S300's old bookmark must not satisfy S1300i")
        try s1300iStore.saveFirmware(at: s1300iURL)
        XCTAssertEqual(s1300iStore.selectedFilename, "1300i_0D12.nal")
        XCTAssertEqual(try s1300iStore.loadFirmwarePayload()?.count, EpjitsuCommandEngine.firmwarePayloadLength)
    }

    func testS1300iUsesTheCommonEpjitsuBootstrapAndIdentityProtocol() async throws {
        var identityResponse = Data("FUJITSU ".utf8)
        identityResponse.append(Data("ScanSnap S1300i ".utf8))
        identityResponse.append(Data(repeating: 0, count: 8))
        XCTAssertEqual(identityResponse.count, 0x20)

        let transport = ScriptedUSBTransport(reads: [Data([0x10, 0x00]), identityResponse])
        let engine = EpjitsuCommandEngine(transport: transport, profile: .s1300i)
        let result = try await engine.prepare(firmwarePayload: nil)
        XCTAssertEqual(result, EpjitsuProtocolIdentity(vendor: "FUJITSU", model: "ScanSnap S1300i"))
        XCTAssertEqual(transport.capturedWrites(), [Data([0x1b, 0x03]), Data([0x1b, 0x13])])
    }

    func testEpjitsu1300FamilyButtonSupport() {
        for (productID, profile) in [(UInt16(0x11ed), EpjitsuScanSnapModelProfile.s1300), (0x128d, .s1300i)] {
            let identity = usbIdentity(productID)
            let device = EpjitsuScanSnapDriver(firmwareProvider: { nil }).makeDevice(identity: identity, transport: nil)
            let events = (device as! ScannerHardwareEventSource).hardwareEventCapabilities
            XCTAssertEqual(events.scanButton, .supportedValidated, profile.name)
            XCTAssertTrue(events.supportsOneTouchScanning, profile.name)
        }
    }

    func testEpjitsuPagesFollowTheSelectedColorMode() throws {
        // Left half light red, right half dark blue, with one surplus row.
        let light: [UInt8] = [250, 150, 140], dark: [UInt8] = [10, 20, 120]
        var rgb: [UInt8] = []
        for _ in 0..<17 { for x in 0..<32 { rgb += x < 16 ? light : dark } }
        func page(_ mode: ScanColorMode) throws -> NSBitmapImageRep {
            let page = try EpjitsuAcquiredPage(side: .front, width: 32, height: 16, resolutionDPI: 300, rgb: rgb, colorMode: mode)
            return try XCTUnwrap(NSBitmapImageRep(data: page.data))
        }
        for profile in EpjitsuScanSnapModelProfile.all {
            for mode in ScanColorMode.allCases { XCTAssertTrue(profile.capabilities.supports(mode), profile.name) }
        }
        XCTAssertEqual(try page(.color).samplesPerPixel, 3)
        let gray = try page(.gray), lineart = try page(.lineart)
        XCTAssertEqual(gray.samplesPerPixel, 1)
        XCTAssertEqual(gray.pixelsHigh, 16)
        var sample = [0]
        gray.getPixel(&sample, atX: 4, y: 8); XCTAssertEqual(Double(sample[0]), 180, accuracy: 4)
        gray.getPixel(&sample, atX: 28, y: 8); XCTAssertEqual(Double(sample[0]), 50, accuracy: 4)
        XCTAssertEqual(lineart.samplesPerPixel, 1)
        lineart.getPixel(&sample, atX: 4, y: 8); XCTAssertGreaterThan(sample[0], 250)
        lineart.getPixel(&sample, atX: 28, y: 8); XCTAssertLessThan(sample[0], 5)
    }

    func testS1300PollsUntilStoppedAndDeliversOnlyNewPresses() async throws {
        let released = Data([0x40, 0x80, 0, 0])
        let pressed = Data([0x40, 0x81, 0, 0])
        let replies = [released, pressed, Data([0x15]), pressed, released, pressed]
        let transport = ScriptedUSBTransport(reads: [
            pressed, Data(), // stale reply and end of drain before bootstrap
            Data([0x10, 0]), Data(repeating: 0, count: 32)
        ] + replies)
        let device = EpjitsuScanSnapDriver(firmwareProvider: { nil })
            .makeDevice(identity: usbIdentity(0x11ed), transport: transport)
        let source = try XCTUnwrap(device as? ScannerHardwareEventSource)
        try await device.open()
        let stream = try await source.startHardwareEventObservation()
        var events: [ScannerHardwareEvent] = []
        for await event in stream {
            events.append(event)
            if events.count == 2 { break }
        }
        await device.close()
        XCTAssertEqual(events, [.scanButtonPressed, .scanButtonPressed])
        XCTAssertEqual(transport.abortCount, 0)
        XCTAssertEqual(transport.capturedWrites(), [Data([0x1b, 3]), Data([0x1b, 0x13])]
                       + Array(repeating: Data([0x1b, 0x33]), count: replies.count))
    }

    func testS1300SeriesClosesMonitorBeforeReplacement() async throws {
        for id: UInt16 in [0x11ed, 0x128d] {
            let driver = ButtonMonitoringDriver()
            let coordinator = HardwareScanCoordinator(
                registry: ScannerDriverRegistry(drivers: [driver]),
                onEvent: { _, _, _ in }, onDiagnostic: { XCTFail($0) }
            )
            coordinator.start(identity: usbIdentity(id))
            try await waitUntil { driver.observationStartCount == 1 }
            coordinator.start(identity: usbIdentity(id))
            try await waitUntil { driver.observationStartCount == 2 }
            await coordinator.stop()
            XCTAssertEqual(driver.sessions, ["open", "close", "open", "close"])
        }
    }

    func testS1300ManualScanTakesOverThenRestartsMonitoring() async throws {
        let scanner = usbIdentity(0x11ed)
        let driver = ButtonMonitoringDriver()
        let viewModel = try makeViewModel(discovery: StaticDiscovery([scanner]), registry: ScannerDriverRegistry(drivers: [driver]))
        viewModel.hardwareButtonSettings.enabled = true
        await viewModel.refreshDevices()
        try await waitUntil { driver.observationStartCount == 1 }
        await viewModel.startScan()
        try await waitUntil { driver.observationStartCount == 2 }
        XCTAssertEqual(driver.sessions, ["open", "close", "open", "close", "open"])
        XCTAssertFalse(viewModel.isScanning)
    }

    func testUnsupportedButtonDoesNotOpenScanner() async throws {
        let driver = ButtonMonitoringDriver()
        driver.buttonSupport = .unsupported
        var diagnostics: [String] = []
        let coordinator = HardwareScanCoordinator(
            registry: ScannerDriverRegistry(drivers: [driver]),
            onEvent: { _, _, _ in }, onDiagnostic: { diagnostics.append($0) }
        )
        coordinator.start(identity: usbIdentity(0x11ed))
        try await waitUntil { !diagnostics.isEmpty }
        await coordinator.stop()
        XCTAssertTrue(driver.sessions.isEmpty)
        XCTAssertEqual(driver.observationStartCount, 0)
    }

    func testEpjitsuAcquisitionFamilies() {
        XCTAssertEqual(EpjitsuScanSnapModelProfile.s1300i.protocolFamily, .s1300i)
        XCTAssertEqual(EpjitsuScanSnapModelProfile.s1300.protocolFamily, .s1300)
        for profile in [EpjitsuScanSnapModelProfile.s300, .s300M] {
            XCTAssertEqual(profile.protocolFamily, .s300, profile.name)
        }
    }

    func testS1300PowerStatusAndFeedRetry() async throws {
        for status: UInt8 in [0x10, 0x11] {
            let ack = Data([6])
            let transport = ScriptedUSBTransport(reads: [
                Data([status, 0]), Data(repeating: 0, count: 32), ack, Data([0x15]), ack, ack
            ])
            let engine = EpjitsuCommandEngine(transport: transport, profile: .s1300)
            _ = try await engine.prepare(firmwarePayload: nil)
            XCTAssertEqual(engine.usbPower, status == 0x11)
            let fed = try await engine.objectPosition(ingest: true)
            XCTAssertTrue(fed)
            XCTAssertEqual(Array(transport.capturedWrites().suffix(4)),
                           [Data([0x1b, 0xd4]), Data([1]), Data([0x1b, 0xd4]), Data([1])])
        }
    }

    func testS1300iStillRequestsFullUSBTransfers() async throws {
        let transport = ScriptedUSBTransport(reads: [Data(repeating: 0, count: 8096 * 3 + 8)])
        let engine = EpjitsuCommandEngine(transport: transport, profile: .s1300i)
        _ = try await engine.readPayload(8096 * 3, label: "calibration")
        XCTAssertEqual(transport.readLengths, [65536])
    }

    func testS1300GrayscaleAndLineArt() throws {
        let settings = try EpjitsuResolutionSettings.s1300(usbPower: false, requestedResolution: 300)
        var row = Data(repeating: 0, count: settings.lineStride)
        for x in 0..<settings.planeWidth {
            // Red and green produce different intermediate grays on opposite sides of the threshold.
            let plane = x < settings.planeWidth / 2 ? 1 : 2
            row[plane * settings.planeStride + x * 3] = 255
        }
        for mode in [ScanColorMode.gray, .lineart] {
            var options = ScanOptions()
            options.acquisition.source = .adfFront
            options.acquisition.colorMode = mode
            try EpjitsuScanSnapModelProfile.s1300.capabilities.validate(options.forScanner)
            var assembler = EpjitsuPageAssembler(settings: settings, outputResolution: 300, source: .adfFront, colorMode: mode)
            assembler.consume(row, firstLine: 150)
            let page = try XCTUnwrap(assembler.finish(rawLines: 151).first)
            XCTAssertEqual(page.pixelFormat, mode == .gray ? .jpeg : .png)
            let image = try XCTUnwrap(NSBitmapImageRep(data: page.data))
            XCTAssertEqual(image.samplesPerPixel, 1)
            let pixels = try XCTUnwrap(image.bitmapData)
            if mode == .gray {
                XCTAssertEqual(Int(pixels[20]), 77, accuracy: 2)
                XCTAssertEqual(Int(pixels[2400]), 149, accuracy: 2)
            } else {
                XCTAssertEqual(pixels[20], 0)
                XCTAssertEqual(pixels[2400], 255)
            }
        }
    }

    func testS1300PowerProfiles() throws {
        for (dpi, line, plane, block, calibration) in [
            (150, 4256, 1480, 41, 8512), (200, 6144, 2100, 28, 8192),
            (300, 8192, 2800, 21, 8192), (600, 16064, 5440, 10, 16064)
        ] {
            let ac = try EpjitsuResolutionSettings.s1300(usbPower: false, requestedResolution: dpi)
            XCTAssertEqual(ac.lineStride, line * 3)
            XCTAssertEqual(ac.planeStride, plane * 3)
            XCTAssertEqual(ac.blockHeight, block)
            XCTAssertEqual(ac.calibrationLineStride, calibration * 3)
            XCTAssertFalse(ac.shiftsColorPlanes)
            let usb = try EpjitsuResolutionSettings.s1300(usbPower: true, requestedResolution: dpi)
            let other = try EpjitsuResolutionSettings.s1300i(usbPower: true, requestedResolution: dpi)
            XCTAssertEqual(usb.scanWindow, other.scanWindow)
            XCTAssertEqual(usb.lineStride, other.lineStride)
            XCTAssertEqual(usb.gainHeader, ac.gainHeader)
            XCTAssertEqual(usb.offsetHeader, ac.offsetHeader)
            XCTAssertNotEqual(usb.gainHeader, other.gainHeader)
        }
        let ac = try EpjitsuResolutionSettings.s1300(usbPower: false, requestedResolution: 300)
        XCTAssertEqual(Array(ac.coarseCalibrationWindow[24...25]), [0x0a, 0xf0])
        XCTAssertEqual(Array(ac.coarseCalibrationWindow[58...59]), [0x2c, 1])
        XCTAssertEqual(Array(ac.sendCalibrationWindow[24...29]), [0x20, 0, 0, 0, 0, 16])
        XCTAssertEqual(ac.scanWindow[52], 21)
    }

    func testS1300CalibrationReadAndTrailer() async throws {
        let settings = try EpjitsuResolutionSettings.s1300(usbPower: false, requestedResolution: 300)
        let bytes = Data(repeating: 42, count: 24576)
        let transport = ScriptedUSBTransport(reads: [bytes + Data(repeating: 0, count: 8)])
        let engine = EpjitsuCommandEngine(transport: transport, profile: .s1300)
        let result = try await engine.readPayload(settings.calibrationLineStride, label: "calibration")
        XCTAssertEqual(transport.readLengths, [24584])
        XCTAssertEqual(result, bytes)
    }

    func testS1300SheetReadsFullBlocksThenCropsAndDecodesBothSensors() async throws {
        let settings = try EpjitsuResolutionSettings.s1300(usbPower: false, requestedResolution: 150)
        var block = Data(repeating: 0, count: settings.lineStride * 41 + 8)
        for row in 0..<41 {
            for x in 0..<1296 {
                let start = row * settings.lineStride + x * 3
                block[start + settings.planeStride] = 255 // front red
                block[start + 1] = x < 648 ? 255 : 0 // back blue on left before mirroring
            }
        }
        var reads = [Data([6])]
        for offset in stride(from: 0, to: block.count, by: 65536) {
            reads.append(block.subdata(in: offset..<min(offset + 65536, block.count)))
        }
        reads.append(Data([0, 0, 0, 0, 0, 0, 0, 80, 0, 0]))
        let transport = ScriptedUSBTransport(reads: reads + reads)
        let engine = EpjitsuCommandEngine(transport: transport, profile: .s1300)
        var assembler = EpjitsuPageAssembler(settings: settings, outputResolution: 150, source: .adfDuplex, colorMode: .color)
        let lines = try await engine.readSheet(settings) { assembler.consume($0, firstLine: $1) }
        XCTAssertEqual(lines, 80)
        XCTAssertEqual(transport.capturedWrites(), [Data([27, 211]), Data([27, 67]), Data([27, 211]), Data([27, 67])])
        let pages = try assembler.finish(rawLines: lines)
        XCTAssertEqual(pages.map(\.height), [5, 5])
        let front = try XCTUnwrap(NSBitmapImageRep(data: pages[0].data))
        let back = try XCTUnwrap(NSBitmapImageRep(data: pages[1].data))
        XCTAssertGreaterThan(try XCTUnwrap(front.colorAt(x: 50, y: 1)).redComponent, 0.9)
        XCTAssertLessThan(try XCTUnwrap(back.colorAt(x: 50, y: 1)).blueComponent, 0.1)
        XCTAssertGreaterThan(try XCTUnwrap(back.colorAt(x: 1200, y: 1)).blueComponent, 0.9)
    }

    func testS1300iOnACPowerUsesItsOwnGeometryAndWindows() throws {
        let settings = try EpjitsuResolutionSettings.s1300i(usbPower: false, requestedResolution: 300)
        XCTAssertEqual(settings.lineStride, 8096 * 3)
        XCTAssertEqual(settings.blockHeight, 21)
        XCTAssertTrue(settings.shiftsColorPlanes)
        XCTAssertEqual(settings.coarseCalibrationWindow, EpjitsuProtocolTables.setWindowCoarseCalS1300i300)
        // Height 3600 (12 in) as captured from the vendor protocol.
        let window = [UInt8](settings.scanWindow(height: 3600))
        XCTAssertEqual(Array(window[0x18..<0x1e]), [0x0a, 0xc0, 0x00, 0x00, 0x0e, 0x10])
        XCTAssertEqual(window[0x34], 21)
    }

    func testS1300iOnUSBPowerUsesS300WindowsWithItsCalibrationHeaders() throws {
        let settings = try EpjitsuResolutionSettings.s1300i(usbPower: true, requestedResolution: 200)
        XCTAssertEqual(settings.xResolution, 225)
        XCTAssertEqual(settings.yResolution, 200)
        XCTAssertEqual(settings.lineStride, 10584 * 3)
        XCTAssertFalse(settings.shiftsColorPlanes)
        XCTAssertEqual(settings.scanWindow, EpjitsuProtocolTables.setWindowScanS300225U)
        XCTAssertEqual(settings.gainHeader, EpjitsuProtocolTables.sendCal1HeaderS1300iUSB)
        XCTAssertThrowsError(try EpjitsuResolutionSettings.s1300i(usbPower: false, requestedResolution: 1200))
    }

    func testS300FirmwareContainerDropsHeaderAndRequiresFullPayload() throws {
        var file = Data(repeating: 0xaa, count: 0x100)
        file.append(Data((0..<ScanSnapS300CommandEngine.firmwarePayloadLength).map { UInt8(truncatingIfNeeded: $0) }))
        let payload = try ScanSnapS300FirmwareStore.extractPayload(from: file)
        XCTAssertEqual(payload.count, 0x10000)
        XCTAssertEqual(payload.prefix(4), Data([0x00, 0x01, 0x02, 0x03]))
        XCTAssertThrowsError(try ScanSnapS300FirmwareStore.extractPayload(from: Data(repeating: 0, count: 0x10000)))
    }

    func testS300FirmwareBootstrapAndIdentityProtocol() async throws {
        var identityResponse = Data("FUJITSU ".utf8)
        identityResponse.append(Data("ScanSnap S300   ".utf8))
        identityResponse.append(Data(repeating: 0, count: 8))
        XCTAssertEqual(identityResponse.count, 0x20)

        let transport = ScriptedUSBTransport(reads: [
            Data([0x00, 0x00]),
            Data([0x06]),
            Data([0x06]),
            Data([0x06]),
            Data([0x06]),
            Data([0x10, 0x00]),
            identityResponse
        ])
        let engine = ScanSnapS300CommandEngine(transport: transport)
        let payload = Data(repeating: 0x01, count: ScanSnapS300CommandEngine.firmwarePayloadLength)
        let result = try await engine.prepare(firmwarePayload: payload)
        XCTAssertEqual(result, ScanSnapS300ProtocolIdentity(vendor: "FUJITSU", model: "ScanSnap S300"))

        let writes = transport.capturedWrites()
        XCTAssertEqual(writes.count, 9)
        XCTAssertEqual(writes[0], Data([0x1b, 0x03]))
        XCTAssertEqual(writes[1], Data([0x1b, 0x06]))
        XCTAssertEqual(writes[2], Data([0x01, 0x00, 0x01, 0x00]))
        XCTAssertEqual(writes[3], payload)
        XCTAssertEqual(writes[4], Data([0x00]))
        XCTAssertEqual(writes[5], Data([0x1b, 0x16]))
        XCTAssertEqual(writes[6], Data([0x80]))
        XCTAssertEqual(writes[7], Data([0x1b, 0x03]))
        XCTAssertEqual(writes[8], Data([0x1b, 0x13]))
    }

    func testS300HardwareStatusUsesEpjitsuButtonCommand() async throws {
        let transport = ScriptedUSBTransport(reads: [Data([0x00, 0x01, 0x00, 0x00])])
        let engine = ScanSnapS300CommandEngine(transport: transport)

        let status = try await engine.readHardwareStatus()

        XCTAssertEqual(status, Data([0x00, 0x01, 0x00, 0x00]))
        XCTAssertEqual(transport.capturedWrites(), [Data([0x1b, 0x33])])
    }

    private func makeViewModel(discovery: ScannerDiscovery, registry: ScannerDriverRegistry = .live, discoveryRetryDelay: Duration = .seconds(5)) throws -> ScannerWorkspaceViewModel {
        let suiteName = "ScanCoreTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suiteName) }
        return ScannerWorkspaceViewModel(discovery: discovery, registry: registry, outputWriter: ScanOutputWriter(), profileStore: ScanProfileStore(defaults: defaults), automaticRefreshDelay: .milliseconds(20), discoveryRetryDelay: discoveryRetryDelay)
    }

    private func usbIdentity(_ productID: UInt16) -> ScannerIdentity {
        ScannerIdentity(
            name: "ScanSnap USB 0x\(String(format: "%04x", productID))",
            manufacturer: "Fujitsu",
            model: "Unknown",
            serialNumber: nil,
            connectionKind: .usb,
            usbDeviceID: USBDeviceID(vendorID: 0x04c5, productID: productID),
            locationID: 1
        )
    }

    private func waitUntil(timeout: Duration = .seconds(2), _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            guard ContinuousClock.now < deadline else { return XCTFail("Condition not met within \(timeout).") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private func makeFrame(pageIndex: Int, blank: Bool, width: Int = 300, height: Int = 400) throws -> PageFrame {
        let image = NSImage(size: NSSize(width: width, height: height)); image.lockFocus(); NSColor.white.setFill(); NSRect(x: 0, y: 0, width: width, height: height).fill(); if !blank { NSColor.black.setFill(); NSRect(x: 30, y: 40, width: width - 60, height: 20).fill() }; image.unlockFocus(); let tiff = try XCTUnwrap(image.tiffRepresentation); let rep = try XCTUnwrap(NSBitmapImageRep(data: tiff)); let data = try XCTUnwrap(rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9])); return PageFrame(pageIndex: pageIndex, side: .front, pixelFormat: .jpeg, width: width, height: height, resolutionDPI: 300, data: data)
    }

    private func makeTwoToneImage(light: UInt8, dark: UInt8) throws -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let data = Data([light, light, light, 255, dark, dark, dark, 255])
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        return try XCTUnwrap(CGImage(width: 2, height: 1, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 8, space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    private func rgbaPixels(from image: CGImage) throws -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try XCTUnwrap(CGContext(data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return pixels
    }
}

private struct StaticDiscovery: ScannerDiscovery {
    let identities: [ScannerIdentity]
    init(_ identities: [ScannerIdentity]) { self.identities = identities }
    func discover() async -> [ScannerIdentity] { identities }
}

@MainActor
private final class ObservableDiscovery: ScannerDiscovery {
    var identities: [ScannerIdentity]
    private(set) var discoverCount = 0
    private var onChange: (@MainActor () -> Void)?
    init(identities: [ScannerIdentity] = []) { self.identities = identities }
    func discover() async -> [ScannerIdentity] { discoverCount += 1; return identities }
    func observeChanges(_ onChange: @escaping @MainActor () -> Void) { self.onChange = onChange }
    func simulateChange() { onChange?() }
}

/// A scanner whose button monitoring can be observed: it records every start
/// of hardware-event observation and scans an empty feeder.
private final class ButtonMonitoringDriver: ScannerDriver {
    let name = "Button monitoring test driver"
    let supportedUSBDeviceIDs: Set<USBDeviceID> = []
    var sessions: [String] = []
    var buttonSupport: ScannerHardwareEventSupportState = .supportedValidated
    private(set) var observedIdentityIDs: [String] = []
    var observationStartCount: Int { observedIdentityIDs.count }
    func canDrive(_ identity: ScannerIdentity) -> Bool { true }
    func makeDevice(identity: ScannerIdentity, transport: USBDeviceTransport?) -> ScannerDevice { ButtonMonitoringDevice(identity: identity, driver: self) }
    func recordObservationStart(of identity: ScannerIdentity) { observedIdentityIDs.append(identity.id) }
}

private final class ButtonMonitoringDevice: ScannerDevice, ScannerHardwareEventSource {
    let identity: ScannerIdentity
    let capabilities = ScannerCapabilities(sources: ScanSource.allCases, colorModes: ScanColorMode.allCases, resolutionsDPI: [150, 300, 600], supportsDuplex: true)
    let status: ScannerStatus = .idle
    var hardwareEventCapabilities: ScannerHardwareEventCapabilities {
        ScannerHardwareEventCapabilities(scanButton: driver.buttonSupport, supportsOneTouchScanning: driver.buttonSupport != .unsupported, detail: "Test scanner")
    }
    private let driver: ButtonMonitoringDriver
    init(identity: ScannerIdentity, driver: ButtonMonitoringDriver) { self.identity = identity; self.driver = driver }
    func open() async throws { driver.sessions.append("open") }
    func close() async { driver.sessions.append("close") }
    func cancel() async {}
    func startScan(options: ScanOptions) async throws -> AsyncThrowingStream<PageFrame, Error> { AsyncThrowingStream { $0.finish() } }
    func startHardwareEventObservation() async throws -> AsyncStream<ScannerHardwareEvent> {
        driver.recordObservationStart(of: identity)
        return AsyncStream { _ in }
    }
    func stopHardwareEventObservation() async {}
}

nonisolated private final class ScriptedUSBTransport: USBDeviceTransport, @unchecked Sendable {
    let identity = ScannerIdentity(
        name: "Scripted S300",
        manufacturer: "Fujitsu",
        model: "S300",
        serialNumber: nil,
        connectionKind: .usb,
        usbDeviceID: USBDeviceID(vendorID: 0x04c5, productID: 0x1156),
        locationID: 1
    )
    var endpointSummary: String { "scripted bulk endpoints" }

    private(set) var readLengths: [Int] = []
    private var reads: [Data]
    private var writes: [Data] = []

    init(reads: [Data]) {
        self.reads = reads
    }

    func open() async throws {}
    func close() async {}
    private(set) var abortCount = 0
    func abort() async { abortCount += 1 }

    func controlTransfer(request: USBControlRequest) async throws -> Data {
        throw ScannerError.protocolNotImplemented("No control transfers in scripted transport.")
    }

    func bulkWrite(endpoint: UInt8, data: Data, timeoutMilliseconds: UInt32) async throws {
        writes.append(data)
    }

    func bulkRead(endpoint: UInt8, length: Int, timeoutMilliseconds: UInt32) async throws -> Data {
        readLengths.append(length)
        guard !reads.isEmpty else {
            throw ScannerError.transportUnavailable("Scripted transport has no queued read.")
        }
        return reads.removeFirst()
    }

    func capturedWrites() -> [Data] {
        writes
    }
}
