import Foundation

protocol ScannerDevice: AnyObject {
    var identity: ScannerIdentity { get }
    var capabilities: ScannerCapabilities { get }
    var status: ScannerStatus { get }

    func open() async throws
    func close() async
    func startScan(options: ScanOptions) async throws -> AsyncThrowingStream<PageFrame, Error>
    func cancel() async
}

enum ScannerHardwareEvent: Equatable, Sendable {
    case scanButtonPressed
    case feederChanged(hasPaper: Bool)
    case diagnostic(String)
}

enum ScannerHardwareEventSupportState: String, Codable, Sendable {
    case unsupported
    case supportedUnvalidated
    case supportedValidated

    var label: String {
        switch self {
        case .unsupported: "Not supported"
        case .supportedUnvalidated: "Supported, not yet hardware-validated"
        case .supportedValidated: "Supported and hardware-validated"
        }
    }
}

struct ScannerHardwareEventCapabilities: Equatable, Codable, Sendable {
    let scanButton: ScannerHardwareEventSupportState
    let supportsOneTouchScanning: Bool
    let detail: String

    var supportsButtonEvents: Bool { scanButton != .unsupported }
}

/// Optional event source implemented by backends that can observe a physical
/// scanner button without coupling that protocol to the scan pipeline.
protocol ScannerHardwareEventSource: AnyObject {
    var hardwareEventCapabilities: ScannerHardwareEventCapabilities { get }
    func startHardwareEventObservation() async throws -> AsyncStream<ScannerHardwareEvent>
    func stopHardwareEventObservation() async
}

protocol ScannerDriver {
    var name: String { get }
    var supportedUSBDeviceIDs: Set<USBDeviceID> { get }

    func canDrive(_ identity: ScannerIdentity) -> Bool
    func makeDevice(identity: ScannerIdentity, transport: USBDeviceTransport?) -> ScannerDevice
}

extension ScannerDriver {
    func canDrive(_ identity: ScannerIdentity) -> Bool {
        guard let usbDeviceID = identity.usbDeviceID else { return false }
        return supportedUSBDeviceIDs.contains(usbDeviceID)
    }
}

protocol ScannerDiscovery {
    func discover() async -> [ScannerIdentity]
    /// Calls `onChange` whenever a scanner may have been connected or
    /// disconnected, so callers can refresh without polling.
    func observeChanges(_ onChange: @escaping @MainActor () -> Void)
    /// Reports whether another program keeps a scanner's Scan button from reaching this app.
    func observeScanButtonBlocked(_ onChange: @escaping @MainActor (Bool) -> Void)
}

extension ScannerDiscovery {
    /// Discoveries without live notifications only support explicit refreshes.
    func observeChanges(_ onChange: @escaping @MainActor () -> Void) {}
    func observeScanButtonBlocked(_ onChange: @escaping @MainActor (Bool) -> Void) {}
}

nonisolated protocol USBDeviceTransport: Sendable {
    var identity: ScannerIdentity { get }
    var endpointSummary: String { get async }

    func open() async throws
    func close() async
    func abort() async
    /// Resets the USB device so a scanner that stopped accepting commands
    /// responds again, without unplugging it or restarting the Mac.
    func reset() async throws
    func controlTransfer(request: USBControlRequest) async throws -> Data
    func bulkWrite(endpoint: UInt8, data: Data, timeoutMilliseconds: UInt32) async throws
    func bulkRead(endpoint: UInt8, length: Int, timeoutMilliseconds: UInt32) async throws -> Data
}

extension USBDeviceTransport {
    func abort() async {}
    func reset() async throws {
        throw ScannerError.transportUnavailable("This USB transport cannot reset the device.")
    }
}

struct USBControlRequest: Sendable {
    let requestType: UInt8
    let request: UInt8
    let value: UInt16
    let index: UInt16
    let data: Data
    let timeoutMilliseconds: UInt32
}

final class ScannerDriverRegistry {
    private let drivers: [ScannerDriver]

    init(drivers: [ScannerDriver]) {
        self.drivers = drivers
    }

    static let live = ScannerDriverRegistry(
        drivers: [
            EpjitsuScanSnapDriver(),
            FujitsuScanSnapS1500Driver(),
            FujitsuScanSnapIX500Driver(),
            FujitsuScanSnapIX500WiFiDriver(),
            FujitsuScanSnapIX1500Driver(),
            FujitsuScanSnapIX1600Driver(),
            FujitsuScanSnapIX1300Driver(),
            FujitsuScanSnapIX1400Driver(),
            FujitsuFiSeriesDriver(),
            ImageCaptureScannerDriver()
        ]
    )

    func driver(for identity: ScannerIdentity) -> ScannerDriver? {
        drivers.first { $0.canDrive(identity) }
    }

    func makeDevice(identity: ScannerIdentity, transport: USBDeviceTransport?) -> ScannerDevice? {
        driver(for: identity)?.makeDevice(identity: identity, transport: transport)
    }

    func capabilities(for identity: ScannerIdentity) -> ScannerCapabilities? {
        driver(for: identity)?.makeDevice(identity: identity, transport: nil).capabilities
    }
}
