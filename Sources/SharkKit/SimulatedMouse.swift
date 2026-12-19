import Foundation
import IOKit

/// A mouse that exists only in memory, for showing and testing how the app copes with mice
/// that answer some requests, none, or wrongly. Nothing here touches a real device
public final class SimulatedMouse: MouseLink, @unchecked Sendable {
    public struct Behavior: Sendable {
        /// The reports the mouse returns when asked
        public var answers: Set<ReportKey>
        /// Whether a settings report sent to the mouse changes what it holds
        public var storesWrites = true
        /// Whether the mouse sends a status reply after a settings report
        public var repliesToWrites = true
        /// What that status reply says
        public var acceptsWrites = true
        /// Whether a settings report only counts right after the report naming profile 1 of 1,
        /// as on variants
        public var needsPreamble = false
        public var isBehindDongle = false
        /// A mouse on Bluetooth has no feature reports: it takes requests and whole reports
        public var isOnBluetooth = false
        /// The reports whose first two requests go unanswered
        public var slowToAnswer: Set<ReportKey> = []
        /// 0 makes every exchange instant, for unit tests
        public var timeScale = 1.0

        public init(answers: Set<ReportKey> = [.version, .polling, .lighting, .dpi, .combined, .profiles]) {
            self.answers = answers
        }
    }

    public static let everyReport: Set<ReportKey> = [.version, .polling, .lighting, .dpi, .buttons, .combined, .profiles]

    public let model: KnownModel
    public let productID: Int
    public let name: String
    let transport: MouseTransport
    private let lock = NSLock()
    private var behavior: Behavior
    private var isAsleepNow = false
    private var version: [UInt8]
    private var profiles = ProfileSettings(current: 1, count: ProfileSettings.maximumCount)
    private var stored: [Int: RawReports] = [:]
    /// The read the last handshake allowed
    private var granted: (id: UInt8, profile: Int)?
    private var ignoredRequests: [ReportKey: Int] = [:]
    private var lastWasPreamble = false
    private var batteryTimer: Timer?
    var onInput: (([UInt8]) -> Void)?

    /// `reports` are what the mouse holds at first; the model's factory defaults where left out
    public init(
        model: KnownModel,
        behavior: Behavior = Behavior(),
        versionReport: [UInt8] = [0x0b, 0x08, 0x01, 0x07, 0x00, 0x00, 0x00, 0x00],
        reports: RawReports = [:]
    ) {
        self.model = model
        self.behavior = behavior
        version = versionReport
        transport = behavior.isOnBluetooth ? .bluetooth : behavior.isBehindDongle ? .dongle : .cable
        switch transport {
        case .cable: productID = model.wiredProductID
        case .dongle: productID = MouseUSB.dongleProductID
        case .bluetooth: productID = model.bluetoothProductID
        }
        name = transport == .dongle ? "2.4G dongle (simulated)" : "\(model.name) (simulated)"
        for profile in 1...ProfileSettings.maximumCount {
            var own = RawReports()
            for spec in ReadSpec.settings {
                guard var report = reports[spec.key] ?? FactoryDefaults.report(spec.key, for: model, isWired: !behavior.isBehindDongle)
                else { continue }
                report[2] = UInt8(profile)
                own[spec.key] = report
            }
            stored[profile] = own
        }
    }

    /// A connection to this mouse without a monitor, with status replies delivered to it
    public func connect() -> MouseConnection {
        let connection = MouseConnection(link: self)
        onInput = { [weak connection] data in
            if let event = MouseEvent(data: data) { connection?.record(event) }
        }
        return connection
    }

    /// A sleeping mouse answers nothing and sends nothing
    public var isAsleep: Bool {
        get { lock.withLock { isAsleepNow } }
        set { lock.withLock { isAsleepNow = newValue } }
    }

    /// What the mouse holds for a profile
    public func report(_ key: ReportKey, profile: Int = 1) -> [UInt8]? {
        lock.withLock { stored[profile]?[key] }
    }

    private let identifier = UUID().uuidString

    public var details: DeviceDetails {
        DeviceDetails(
            productName: name,
            manufacturer: "Simulated",
            vendorID: transport == .bluetooth ? MouseBluetooth.vendorID : MouseUSB.vendorID,
            productID: productID,
            transport: transport == .bluetooth ? "Bluetooth" : "USB",
            usagePage: MouseUSB.configUsagePage,
            usage: MouseUSB.configUsage,
            bluetooth: transport == .bluetooth ? BluetoothDetails(identifier: identifier) : nil
        )
    }

    var timeScale: Double { behavior.timeScale }

    func reconnect() -> IOReturn { kIOReturnSuccess }

    // MARK: Events

    func powerOn() {
        sendBattery()
        batteryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.sendBattery() }
    }

    func powerOff() {
        batteryTimer?.invalidate()
        batteryTimer = nil
        onInput = nil
    }

    private func sendBattery() {
        guard !isAsleep else { return }
        let level: UInt8 = model.batteryPercent(level: 8) == 80 ? 8 : 80
        onInput?([model.id, 0x40, 0x00, level])
    }

    private func send(_ event: [UInt8]) {
        if behavior.timeScale == 0 {
            onInput?(event)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05 * behavior.timeScale) { [weak self] in self?.onInput?(event) }
        }
    }

    // MARK: Reports

    func setFeature(_ report: [UInt8]) -> IOReturn {
        guard let id = report.first, report.count > 4 else { return kIOReturnBadArgument }
        let reply: [UInt8]? = lock.withLock {
            guard !isAsleepNow else {
                granted = nil
                return nil
            }
            if behavior.isOnBluetooth, !BluetoothFrame.writableReports.contains(where: { ReadSpec.spec(for: $0).id == id }) {
                return nil
            }
            if id == MouseUSB.handshakeReport {
                let key = ReportKey.allCases.first { ReadSpec.spec(for: $0).id == report[1] }
                if let key, behavior.slowToAnswer.contains(key), ignoredRequests[key, default: 0] < 2 {
                    ignoredRequests[key, default: 0] += 1
                    granted = nil
                    return nil
                }
                granted = key.map(behavior.answers.contains) == true ? (report[1], Int(report[4])) : nil
                return nil
            }
            let isPreamble = id == ReadSpec.profiles.id
            let counts = !behavior.needsPreamble || isPreamble || lastWasPreamble
            lastWasPreamble = isPreamble
            if behavior.storesWrites, counts { store(report) }
            return behavior.repliesToWrites ? [model.id, 0x50, behavior.acceptsWrites ? 0x00 : 0x01, id] : nil
        }
        if let reply { send(reply) }
        return kIOReturnSuccess
    }

    private func store(_ report: [UInt8]) {
        if report[0] == ReadSpec.profiles.id {
            if let sent = ProfileSettings(report: report) { profiles = sent }
            return
        }
        guard let spec = ReadSpec.settings.first(where: { $0.id == report[0] }), spec.isPlausible(report) else { return }
        stored[Int(report[2])]?[spec.key] = report
    }

    func query(_ request: [UInt8]) -> [UInt8]? {
        lock.withLock {
            guard behavior.isOnBluetooth, !isAsleepNow else { return nil }
            switch request {
            case BluetoothFrame.versionRequest:
                return [request[0], version[2], version[3]]
            case BluetoothFrame.settingsRequest:
                guard let held = stored[profiles.current] else { return nil }
                let combined = Self.combined(from: held, profile: profiles.current)
                return [request[0]] + combined[3..<Self.bluetoothBlockEnd]
            default:
                return nil
            }
        }
    }

    /// The block sent over Bluetooth stops after the low byte of the buttons' checksum
    private static let bluetoothBlockEnd = 120

    func getFeature(_ id: UInt8, length: Int) -> (result: IOReturn, report: [UInt8]) {
        guard !behavior.isOnBluetooth else { return (kIOReturnUnsupported, []) }
        var answer = [UInt8](repeating: 0, count: length)
        answer[0] = id
        lock.withLock {
            if id == MouseUSB.handshakeReport {
                answer[1] = granted == nil ? 0x00 : 0x01
            } else if let allowed = granted, allowed.id == id, let held = held(id, profile: allowed.profile) {
                granted = nil
                answer = Array((held + [UInt8](repeating: 0, count: length)).prefix(length))
            }
        }
        return (kIOReturnSuccess, answer)
    }

    private func held(_ id: UInt8, profile: Int) -> [UInt8]? {
        switch id {
        case ReadSpec.version.id: return version
        case ReadSpec.profiles.id: return profiles.writeReport
        case ReadSpec.combined.id: return stored[profile].map { Self.combined(from: $0, profile: profile) }
        default: return ReadSpec.settings.first { $0.id == id }.flatMap { stored[profile]?[$0.key] }
        }
    }

    /// The combined report a mouse holding these settings reports returns
    static func combined(from parts: RawReports, profile: Int) -> [UInt8] {
        var report = [UInt8](repeating: 0, count: ReadSpec.combined.length)
        report[0] = ReadSpec.combined.id
        report[1] = UInt8(ReadSpec.combined.length)
        report[2] = UInt8(profile)
        func place(_ key: ReportKey, _ range: ClosedRange<Int>, at start: Int, checksumAt checksum: Int? = nil) {
            guard let part = parts[key] else { return }
            report.replaceSubrange(start...(start + range.count - 1), with: part[range])
            guard let checksum else { return }
            // The split report holds its checksum high byte first, right after the settings
            report[checksum] = part[range.upperBound + 2]
            report[checksum + 1] = part[range.upperBound + 1]
        }
        place(.polling, 3...4, at: 3)
        place(.dpi, 3...49, at: 5, checksumAt: 53)
        place(.lighting, 3...10, at: 55, checksumAt: 63)
        place(.buttons, 3...56, at: 65, checksumAt: 119)
        return report
    }
}
