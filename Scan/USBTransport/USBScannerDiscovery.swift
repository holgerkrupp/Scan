import Foundation
import IOKit
import IOKit.usb

final class USBScannerDiscovery: ScannerDiscovery {
    private let matchingVendorIDs: Set<UInt16>
    private var monitor: USBDeviceMonitor?

    init(matchingVendorIDs: Set<UInt16> = [0x04c5]) {
        self.matchingVendorIDs = matchingVendorIDs
    }

    func discover() async -> [ScannerIdentity] {
        USBDeviceEnumerator().discoverDevices(matchingVendorIDs: matchingVendorIDs)
    }

    func observeChanges(_ onChange: @escaping @MainActor () -> Void) {
        monitor = USBDeviceMonitor(matchingVendorIDs: matchingVendorIDs, onChange: onChange)
    }
}

/// Watches the IORegistry for USB devices of the given vendors being attached
/// or detached. Notifications are delivered on the main queue.
final class USBDeviceMonitor {
    nonisolated(unsafe) private let port: IONotificationPortRef
    private var iterators: [io_iterator_t] = []
    private let onChange: @MainActor () -> Void

    init(matchingVendorIDs: Set<UInt16>, onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
        port = IONotificationPortCreate(kIOMainPortDefault)
        IONotificationPortSetDispatchQueue(port, .main)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for vendorID in matchingVendorIDs {
            for notification in [kIOFirstMatchNotification, kIOTerminatedNotification] {
                let matching = IOServiceMatching(kIOUSBDeviceClassName) as NSMutableDictionary
                // USB matching rules ignore idVendor on its own, so compare it as a plain registry property.
                matching[kIOPropertyMatchKey] = ["idVendor": NSNumber(value: vendorID)]
                var iterator: io_iterator_t = 0
                let result = IOServiceAddMatchingNotification(port, notification, matching as CFDictionary, { refcon, iterator in
                    guard let refcon else { return }
                    MainActor.assumeIsolated {
                        USBDeviceMonitor.drain(iterator)
                        Unmanaged<USBDeviceMonitor>.fromOpaque(refcon).takeUnretainedValue().onChange()
                    }
                }, refcon, &iterator)
                guard result == KERN_SUCCESS else { continue }
                // Draining arms the notification; devices already attached are not a change.
                Self.drain(iterator)
                iterators.append(iterator)
            }
        }
    }

    deinit {
        iterators.forEach { IOObjectRelease($0) }
        IONotificationPortDestroy(port)
    }

    private static func drain(_ iterator: io_iterator_t) {
        while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
    }
}

struct USBDeviceEnumerator {
    func discoverDevices(matchingVendorIDs: Set<UInt16>) -> [ScannerIdentity] {
        let matching = IOServiceMatching(kIOUSBDeviceClassName)
        var iterator: io_iterator_t = 0
        let result = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
        guard result == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }

        var identities: [ScannerIdentity] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }

            guard
                let vendorID = readUInt16Property("idVendor", from: service),
                matchingVendorIDs.contains(vendorID),
                let productID = readUInt16Property("idProduct", from: service)
            else {
                continue
            }

            let productName = readStringProperty("USB Product Name", from: service)
                ?? readStringProperty("Product Name", from: service)
                ?? "USB Scanner"
            let manufacturer = readStringProperty("USB Vendor Name", from: service)
                ?? readStringProperty("Manufacturer", from: service)
                ?? "Fujitsu"
            let serial = readStringProperty("USB Serial Number", from: service)
            let locationID = readUInt32Property("locationID", from: service)
            let deviceID = USBDeviceID(vendorID: vendorID, productID: productID)

            identities.append(
                ScannerIdentity(
                    name: productName,
                    manufacturer: manufacturer,
                    model: productName,
                    serialNumber: serial,
                    connectionKind: .usb,
                    usbDeviceID: deviceID,
                    locationID: locationID
                )
            )
        }

        return identities.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Scalar IORegistry properties (strings, numbers, booleans) of the USB
    /// device matching `identity`, rendered as text for the details dialog.
    /// Reading the registry never opens the device.
    func registryProperties(for identity: ScannerIdentity) -> [String: String] {
        guard let usbDeviceID = identity.usbDeviceID else { return [:] }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kIOUSBDeviceClassName), &iterator) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(iterator) }

        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard readUInt16Property("idVendor", from: service) == usbDeviceID.vendorID,
                  readUInt16Property("idProduct", from: service) == usbDeviceID.productID,
                  identity.locationID == nil || readUInt32Property("locationID", from: service) == identity.locationID
            else { continue }
            var unmanaged: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &unmanaged, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let properties = unmanaged?.takeRetainedValue() as? [String: Any]
            else { return [:] }
            return Self.renderScalarProperties(properties)
        }
        return [:]
    }

    static func renderScalarProperties(_ properties: [String: Any]) -> [String: String] {
        var rendered: [String: String] = [:]
        for (key, value) in properties {
            switch value {
            case let string as String: rendered[key] = string
            case let number as NSNumber:
                if CFGetTypeID(number) == CFBooleanGetTypeID() { rendered[key] = number.boolValue ? "Yes" : "No" }
                else if CFNumberIsFloatType(number) { rendered[key] = number.stringValue }
                else { rendered[key] = "\(number.int64Value) (0x\(String(number.int64Value, radix: 16)))" }
            default: continue
            }
        }
        return rendered
    }

    private func readUInt16Property(_ key: String, from service: io_service_t) -> UInt16? {
        readNumberProperty(key, from: service).map { UInt16(truncatingIfNeeded: $0.uint32Value) }
    }

    private func readUInt32Property(_ key: String, from service: io_service_t) -> UInt32? {
        readNumberProperty(key, from: service)?.uint32Value
    }

    private func readNumberProperty(_ key: String, from service: io_service_t) -> NSNumber? {
        let value = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)
        return value?.takeRetainedValue() as? NSNumber
    }

    private func readStringProperty(_ key: String, from service: io_service_t) -> String? {
        let value = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)
        return value?.takeRetainedValue() as? String
    }
}

nonisolated final class IOKitUSBDeviceTransport: @unchecked Sendable, USBDeviceTransport {
    let identity: ScannerIdentity
    private let hostTransport = ScanUSBHostTransport()
    private let ioQueue = DispatchQueue(label: "de.holgerkrupp.Scan.usb-transport", qos: .userInitiated)

    init(identity: ScannerIdentity) {
        self.identity = identity
        // libusb_exit() can block in darwin_exit() waiting for the hotplug
        // thread, and it tore the context down under a concurrent abort
        // (crash 2026-10-20 10:46). One process-wide context avoids both.
        hostTransport.usesSharedLibUSBContext = true
        if let usbDeviceID = identity.usbDeviceID,
           let profile = EpjitsuScanSnapModelProfile.profile(for: usbDeviceID),
           profile == .s1300 || profile == .s1300i {
            hostTransport.clearsEndpointHalts = false
            hostTransport.configuresUnconfiguredDevice = true
        }
    }

    var endpointSummary: String {
        get async {
            await withCheckedContinuation { continuation in
                ioQueue.async {
                    continuation.resume(returning: self.hostTransport.endpointSummary)
                }
            }
        }
    }

    func open() async throws {
        guard let usbDeviceID = identity.usbDeviceID else {
            throw ScannerError.transportUnavailable("Missing USB identity.")
        }
        try await withCheckedThrowingContinuation { continuation in
            ioQueue.async {
                do {
                    try self.hostTransport.open(
                        withVendorID: usbDeviceID.vendorID,
                        productID: usbDeviceID.productID,
                        locationID: self.identity.locationID ?? 0
                    )
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: ScannerError.transportUnavailable(error.localizedDescription))
                }
            }
        }
    }

    func close() async {
        await withCheckedContinuation { continuation in
            ioQueue.async {
                self.hostTransport.close()
                continuation.resume()
            }
        }
    }

    func controlTransfer(request: USBControlRequest) async throws -> Data {
        throw ScannerError.protocolNotImplemented("Control transfers are not used by the Fujitsu SCSI-over-USB command flow.")
    }

    func bulkWrite(endpoint: UInt8, data: Data, timeoutMilliseconds: UInt32) async throws {
        try await withCheckedThrowingContinuation { continuation in
            ioQueue.async {
                do {
                    try self.hostTransport.bulkWrite(data, timeout: TimeInterval(timeoutMilliseconds) / 1000.0)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: ScannerError.transportUnavailable(error.localizedDescription))
                }
            }
        }
    }

    func bulkRead(endpoint: UInt8, length: Int, timeoutMilliseconds: UInt32) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            ioQueue.async {
                do {
                    let data = try self.hostTransport.bulkReadLength(
                        UInt(length),
                        timeout: TimeInterval(timeoutMilliseconds) / 1000.0
                    )
                    continuation.resume(returning: data)
                } catch {
                    continuation.resume(throwing: ScannerError.transportUnavailable(error.localizedDescription))
                }
            }
        }
    }

    func reset() async throws {
        try await withCheckedThrowingContinuation { continuation in
            ioQueue.async {
                do {
                    try self.hostTransport.resetDevice()
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: ScannerError.transportUnavailable(error.localizedDescription))
                }
            }
        }
    }

    func abort() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                try? self.hostTransport.abort()
                continuation.resume()
            }
        }
    }
}
