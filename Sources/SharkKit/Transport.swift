// Everything sent to the mouse goes through `send`, which refuses any report that is not on a
// short allowlist. Report 0x10, the bootloader, can never be sent.
//
// Reads must ask for the exact report length: the firmware only looks at the low byte of the
// requested length.

import CoreBluetooth
import Foundation
import IOKit.hid

public enum MouseError: LocalizedError {
    case managerOpenFailed(IOReturn)
    case notFound
    case requestFailed(report: UInt8, code: IOReturn)
    case readFailed(report: UInt8, code: IOReturn)
    case notAcknowledged(report: UInt8)
    case garbled(report: UInt8)
    case shortRead(report: UInt8, got: Int, expected: Int)
    case writeNotAllowed(report: UInt8)
    case writeFailed(report: UInt8, code: IOReturn)
    case malformed(report: UInt8)
    case notApplied(report: UInt8)
    case notConfirmed(report: UInt8)
    case reconnectFailed(IOReturn)
    case stoppedAnswering
    case incompleteRead

    private static let sleepHint = "On the 2.4G dongle the mouse stops answering while it sleeps: click one of its buttons, then try again."

    public var errorDescription: String? {
        func hex(_ code: IOReturn) -> String { String(format: "0x%08x", UInt32(bitPattern: code)) }
        switch self {
        case .managerOpenFailed(let code):
            // kIOReturnNotPermitted: macOS wants Input Monitoring permission
            return code == kIOReturnNotPermitted
                ? "macOS did not allow access to the mouse. Allow this app under System Settings › Privacy & Security › Input Monitoring, then reopen it."
                : "Could not open the mouse (\(hex(code)))."
        case .notFound:
            return "No Attack Shark mouse was found. Check the USB cable or the dongle."
        case .requestFailed(let report, let code):
            return String(format: "The mouse rejected the request to read report 0x%02x (%@).", report, hex(code))
        case .readFailed(let report, let code):
            return String(format: "Reading report 0x%02x failed (%@).", report, hex(code))
        case .garbled(let report):
            return String(format: "The mouse kept returning damaged data for report 0x%02x. Try again, or use the USB cable.", report)
        case .notAcknowledged(let report):
            return String(format: "The mouse did not answer (report 0x%02x). ", report) + Self.sleepHint
        case .shortRead(let report, let got, let expected):
            return String(format: "Report 0x%02x came back with %d of %d bytes.", report, got, expected)
        case .writeNotAllowed(let report):
            return String(format: "This app does not write report 0x%02x.", report)
        case .writeFailed(let report, let code):
            return String(format: "The mouse rejected the change (report 0x%02x, %@).", report, hex(code))
        case .malformed(let report):
            return String(format: "The change was not sent because report 0x%02x came out malformed. This is a bug in the app.", report)
        case .notConfirmed(let report):
            return "The mouse didn't confirm the change (report \(hexString([report]))). " + Self.sleepHint
        case .stoppedAnswering:
            return "The mouse stopped answering. " + Self.sleepHint
        case .incompleteRead:
            return "The mouse did not return all of its settings, so no backup was saved. On the 2.4G dongle, move the mouse closer to it and try again."
        case .reconnectFailed(let code):
            return "macOS could not reconnect the mouse (\(hex(code)))."
        case .notApplied(let report):
            return String(format: "The mouse did not keep the change: it refused it, or reports different settings from the ones sent (report 0x%02x).", report)
        }
    }
}

/// How a mouse reaches the computer
public enum MouseTransport: String, Sendable, Codable {
    case cable, dongle, bluetooth

    public var name: String {
        switch self {
        case .cable: "USB cable"
        case .dongle: "2.4G dongle"
        case .bluetooth: "Bluetooth"
        }
    }
}

/// What carries reports to one mouse and back: its USB interface, its Bluetooth connection,
/// or a simulated mouse
protocol MouseLink: AnyObject {
    var productID: Int { get }
    var transport: MouseTransport { get }
    var name: String { get }
    var details: DeviceDetails { get }
    /// Scales every wait in an exchange; 1 for a real mouse
    var timeScale: Double { get }
    func setFeature(_ report: [UInt8]) -> IOReturn
    func getFeature(_ id: UInt8, length: Int) -> (result: IOReturn, report: [UInt8])
    func reconnect() -> IOReturn
    /// Over Bluetooth: sends a request and returns the notification that answers it
    func query(_ request: [UInt8]) -> [UInt8]?
    /// Around each exchange, for a link that shares its mouse with another program
    func beginExchange()
    func endExchange()
}

extension MouseLink {
    var transport: MouseTransport { productID == MouseUSB.dongleProductID ? .dongle : .cable }
    func query(_ request: [UInt8]) -> [UInt8]? { nil }
    func beginExchange() {}
    func endExchange() {}
}

final class USBLink: MouseLink {
    let device: IOHIDDevice
    let productID: Int
    let name: String
    let timeScale = 1.0

    init(device: IOHIDDevice) {
        self.device = device
        productID = (IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? Int) ?? 0
        name = (IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String) ?? "Attack Shark mouse"
    }

    var details: DeviceDetails { DeviceDetails(device: device) }

    func setFeature(_ report: [UInt8]) -> IOReturn {
        IOHIDDeviceSetReport(device, kIOHIDReportTypeFeature, CFIndex(report[0]), report, report.count)
    }

    func getFeature(_ id: UInt8, length: Int) -> (result: IOReturn, report: [UInt8]) {
        var buffer = [UInt8](repeating: 0, count: length)
        buffer[0] = id
        var count = length
        let result = IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, CFIndex(id), &buffer, &count)
        return (result, Array(buffer.prefix(count)))
    }

    func reconnect() -> IOReturn {
        USBReconnect.reconnect(vendorID: MouseUSB.vendorID, productID: productID)
    }
}

/// The configuration interface of one mouse, or of the dongle
public final class MouseConnection: @unchecked Sendable {
    let link: MouseLink
    public let productID: Int
    public let name: String
    let connectedAt = Date()
    /// All traffic to one mouse goes through this queue, one request at a time
    private let queue: DispatchQueue
    private let verdictLock = NSLock()
    private var verdicts: [UInt8: (accepted: Bool, time: Date)] = [:]
    /// Reports this mouse left unanswered while it answered others. They are not asked for again,
    /// since each try takes seconds. Only touched on `queue`
    private var unanswered: Set<ReportKey> = []
    /// Reports the mouse has returned. One of these going unanswered means the mouse stopped
    /// answering, and the reads right after it are skipped instead of each timing out
    private var answered: Set<ReportKey> = []
    /// Whether a profiles report goes before each settings report. Only touched on `queue`
    private var needsPreamble = false
    /// The profiles the mouse last reported
    private var lastProfiles: ProfileSettings?
    private var wentQuietAt: Date?
    private var isQuiet: Bool { wentQuietAt.map { Date().timeIntervalSince($0) < 1 } ?? false }

    /// What the mouse said about a report it was sent
    public enum Verdict: Equatable, Sendable {
        case accepted, rejected
        /// No status report arrived in time
        case silent
    }

    init(link: MouseLink) {
        self.link = link
        productID = link.productID
        name = link.name
        queue = DispatchQueue(label: "mouse.hid.\(productID)")
    }

    public var transport: MouseTransport { link.transport }
    public var isWired: Bool { transport == .cable }

    /// Whether this connection can carry a change to the report. Bluetooth takes fewer
    public func canWrite(_ key: ReportKey) -> Bool {
        transport != .bluetooth || BluetoothFrame.writableReports.contains(key)
    }

    public var details: DeviceDetails { link.details }

    /// The firmware version: from the version report, else what the mouse tells the computer
    /// on its cable. A dongle tells its own
    public func firmware(from settings: MouseSettings?) -> FirmwareVersion? {
        settings?.version ?? (isWired ? FirmwareVersion(deviceRelease: details.deviceRelease) : nil)
    }
    /// Names this device in the debug log
    var tag: String { transport == .bluetooth ? "bt" : String(format: "%04x", productID) }

    /// One exchange with the mouse at a time, from this program and from any other sharing it
    private func exclusively<T>(_ exchange: () throws -> T) rethrows -> T {
        try queue.sync {
            if !isHeld { link.beginExchange() }
            defer { if !isHeld { link.endExchange() } }
            return try exchange()
        }
    }

    private var isHeld = false

    /// Keeps the mouse for everything `work` does, so that a command made of several exchanges
    /// is not mixed with another program's. Called from one thread, the one that does the work
    public func holding<T>(_ work: () throws -> T) rethrows -> T {
        queue.sync {
            link.beginExchange()
            isHeld = true
        }
        defer {
            queue.sync {
                isHeld = false
                link.endExchange()
            }
        }
        return try work()
    }

    /// The mouse lent to one run of the command-line tool for an exchange
    private struct Lease {
        let holder: String
        let ended = DispatchSemaphore(value: 0)
        var hasStarted = false
    }

    private let leaseLock = NSLock()
    private var lease: Lease?
    private var leaseUsedAt = Date()
    /// A tool that stopped without a word gives the mouse back this long after it last used it
    private static let leaseIdleLimit: TimeInterval = 3

    var isLent: Bool { leaseLock.withLock { lease != nil } }

    /// Whether `holder` has the mouse right now. Asking keeps its turn alive
    func isLent(to holder: String) -> Bool {
        leaseLock.withLock {
            guard let lease, lease.holder == holder, lease.hasStarted else { return false }
            leaseUsedAt = Date()
            return true
        }
    }

    /// Lends the mouse to `holder`, keeping this app's own exchanges and other holders off it.
    /// False while someone else still has it: the holder asks again. Never waits, so one tool
    /// cannot hold up the answers to another
    func lease(to holder: String) -> Bool {
        leaseLock.withLock {
            if let lease {
                guard lease.holder == holder, lease.hasStarted else { return false }
                leaseUsedAt = Date()
                return true
            }
            let new = Lease(holder: holder)
            lease = new
            leaseUsedAt = Date()
            queue.async { [self] in
                leaseLock.withLock {
                    if lease?.ended === new.ended { lease?.hasStarted = true }
                    leaseUsedAt = Date()
                }
                while new.ended.wait(timeout: .now() + 0.1) == .timedOut {
                    if leaseLock.withLock({ Date().timeIntervalSince(leaseUsedAt) }) > Self.leaseIdleLimit { break }
                }
                leaseLock.withLock {
                    if lease?.ended === new.ended { lease = nil }
                }
            }
            return false
        }
    }

    func endLease(of holder: String) {
        leaseLock.withLock {
            guard lease?.holder == holder else { return }
            lease?.ended.signal()
            lease = nil
        }
    }

    /// Whether a report may be sent to a mouse on USB: a settings report, or a request to
    /// read one. Reports 0x07 and 0x10 are never sent nor asked for
    static func maySend(_ report: [UInt8]) -> Bool {
        guard let id = report.first else { return false }
        if id == MouseUSB.handshakeReport { return report.count > 1 && !MouseUSB.forbiddenReports.contains(report[1]) }
        return settingsReports.contains(id)
    }

    static func mayRead(_ id: UInt8) -> Bool {
        id == MouseUSB.handshakeReport || (ReadSpec.all + [.macro]).contains { $0.id == id && !MouseUSB.forbiddenReports.contains(id) }
    }

    private func pause(_ microseconds: Int) {
        let scaled = Double(microseconds) * link.timeScale
        if scaled >= 1 { usleep(useconds_t(scaled)) }
    }

    /// Has macOS detach and attach the device again, like replugging its cable. Behind the
    /// dongle it is the dongle that is reconnected. No setting changes
    public func reconnect() throws {
        let result = link.reconnect()
        guard result == kIOReturnSuccess else { throw MouseError.reconnectFailed(result) }
    }
    /// Known from the product ID by cable and over Bluetooth. Behind the dongle the model is
    /// only known once a status report arrives
    public var modelFromProductID: KnownModel? {
        transport == .bluetooth ? KnownModel.with(bluetoothProductID: productID) : KnownModel.with(wiredProductID: productID)
    }

    /// The profile the mouse is using, or 1 for a mouse without profiles
    public func activeProfile() -> Int {
        readReport(.profiles).flatMap(ProfileSettings.init(report:))?.current ?? 1
    }

    /// Tells which of the models sharing these identifiers this mouse is: from the buttons it
    /// holds in slots nobody can reassign, else from its version report. Nil when neither
    /// settles it and more than one is possible
    public func identify(_ model: KnownModel) -> KnownModel? {
        let base = model.candidates[0]
        guard base.candidates.count > 1 else { return base }
        return exclusively {
            let buttons = unanswered.contains(.buttons) ? nil : attempt(.buttons)
            let version = attempt(.version)
            if let byButtons = buttons.flatMap(base.recognized(byButtonReport:)) {
                // A version report naming another model leaves the choice open
                let marked = version.map(base.refined(byVersionReport:))
                return marked == nil || marked == base || marked == byButtons ? byButtons : nil
            }
            // Over Bluetooth the version arrives without the bytes that mark a variant
            guard let report = version, transport != .bluetooth else { return nil }
            let recognized = base.recognized(byVersionReport: report)
            guard recognized != base else { return base }
            // Taking a mouse for another model changes how it is written to, so one reply is not enough
            guard let again = attempt(.version), base.recognized(byVersionReport: again) == recognized else { return nil }
            return recognized
        }
    }

    /// Settles how this mouse is written to, once its model is known
    public func prepare(for model: KnownModel) {
        queue.sync { needsPreamble = model.needsWritePreamble }
    }

    /// The mouse's own profiles, so that nothing changes. Only a mouse that never reported
    /// any is named a single profile
    private func writePreamble() throws {
        // Over Bluetooth the mouse's profiles are not known, and it is never told it has one
        guard needsPreamble, canWrite(.profiles) else { return }
        if !unanswered.contains(.profiles) { _ = attempt(.profiles, tracking: false) }
        let profiles = lastProfiles ?? ProfileSettings(current: 1, count: 1)
        if let report = profiles.writeReport { try write(report) }
    }

    /// Asks again for the reports the mouse left unanswered before
    public func forgetUnanswered() {
        queue.sync { unanswered = [] }
    }

    /// One settings report, or nil if the mouse does not return it
    public func readReport(_ key: ReportKey, profile: Int = 1) -> [UInt8]? {
        exclusively { unanswered.contains(key) ? nil : attempt(ReadSpec.spec(for: key), profile: profile) }
    }

    /// Whether the mouse stopped answering just now. The next round of reads tries again
    private func endQuiet() -> Bool {
        defer { wentQuietAt = nil }
        return isQuiet
    }

    /// A read whose failure is an answer, not an error. `tracking` is off for profiles that may not exist
    private func attempt(_ spec: ReadSpec, profile: Int = 1, tracking: Bool = true) -> [UInt8]? {
        guard !isQuiet else { return nil }
        if let report = try? read(spec, profile: profile) {
            if tracking { answered.insert(spec.key) }
            if spec.key == .profiles, let profiles = ProfileSettings(report: report) { lastProfiles = profiles }
            wentQuietAt = nil
            return report
        }
        if tracking, answered.contains(spec.key) { wentQuietAt = Date() }
        DebugLog.shared.note("[\(tag)] no usable answer for \(spec.key.rawValue) (report \(hexString([spec.id])), profile \(profile))")
        return nil
    }

    /// Everything the mouse returns for one profile. A report it does not answer is left out; a
    /// settings report missing on its own is taken from the combined report where that holds it
    /// `remembering` is for the profile in use, the only one sure to exist
    /// Blocks for a second or more; call it off the main thread
    public func readAll(for model: KnownModel, profile: Int = 1, remembering: Bool = true) -> RawReports {
        exclusively {
            var raw = RawReports()
            var missed: Set<ReportKey> = []
            func fetch(_ spec: ReadSpec) {
                guard !unanswered.contains(spec.key) else { return }
                if let report = attempt(spec, profile: profile, tracking: remembering) {
                    raw[spec.key] = report
                } else {
                    missed.insert(spec.key)
                }
            }
            let layout = model.buttonLayout
            var wanted: [ReadSpec] = [.version, .polling, .lighting, .dpi]
            if layout.isReadable { wanted.append(.buttons) }
            for (index, spec) in wanted.enumerated() {
                fetch(spec)
                // A mouse that ignores the first two requests is asleep or never answers reads
                if index == 1, raw.isEmpty {
                    wentQuietAt = nil
                    return raw
                }
                if endQuiet() { return [:] }
            }
            if wanted.contains(where: { raw[$0.key] == nil }) || layout.isInCombinedReport { fetch(.combined) }
            for (key, report) in CombinedReport.parts(of: raw[.combined] ?? []) where raw[key] == nil {
                if key != .buttons || layout.isReadable || layout.isInCombinedReport { raw[key] = report }
            }
            fetch(.profiles)
            // A mouse that answered some requests may have dropped the others just this once
            if remembering, !raw.isEmpty {
                for spec in wanted + [.profiles] where missed.remove(spec.key) != nil { fetch(spec) }
            }
            // What a mouse returned before it stopped answering is not a whole picture
            if endQuiet() { return [:] }
            // Only a mouse that answered something is known to be awake
            if remembering, !raw.isEmpty { unanswered.formUnion(missed) }
            return raw
        }
    }

    /// The settings reports this app may send. Anything else, including 0x07 and 0x10, is refused
    private static let settingsReports: Set<UInt8> = [0x04, 0x05, 0x06, 0x08, 0x09, 0x0c]

    /// The only place that sends anything to the mouse
    private func send(_ report: [UInt8]) -> IOReturn {
        precondition(MouseConnection.maySend(report), "Report not on the write allowlist")
        let result = link.setFeature(report)
        DebugLog.shared.traffic("SET", device: tag, report, result: result)
        return result
    }

    private func requestRead(_ spec: ReadSpec, profile: Int) throws {
        let result = send(spec.request(profile: profile))
        guard result == kIOReturnSuccess else { throw MouseError.requestFailed(report: spec.id, code: result) }
    }

    /// Retries up to 5 times, 200 ms apart
    private func write(_ report: [UInt8]) throws {
        let attempts = 5
        let wait = 200_000
        guard let id = report.first, MouseConnection.settingsReports.contains(id) else {
            throw MouseError.writeNotAllowed(report: report.first ?? 0)
        }
        var result = kIOReturnError
        for _ in 0..<attempts {
            result = send(report)
            if result == kIOReturnSuccess { break }
            pause(wait)
        }
        guard result == kIOReturnSuccess else { throw MouseError.writeFailed(report: id, code: result) }
        pause(wait)  // the mouse needs a moment to store the change
    }

    /// Sends one settings report, then reads it back and checks the mouse stored what was sent
    /// Where the mouse does not return the report, its status reply has to accept it instead
    /// `isSame` settles a read-back that differs in bytes but may hold the same settings
    /// Returns the report as the mouse holds it
    /// Blocks for up to a few seconds; call it off the main thread
    @discardableResult
    public func apply(
        _ report: [UInt8],
        as key: ReportKey,
        profile: Int = 1,
        readingBack: Bool = true,
        isSame: (([UInt8], [UInt8]) -> Bool)? = nil
    ) throws -> [UInt8] {
        let spec = ReadSpec.spec(for: key)
        guard MouseConnection.settingsReports.contains(spec.id), canWrite(key) else {
            throw MouseError.writeNotAllowed(report: spec.id)
        }
        // A report that would fail its own check is a bug in this app, not
        // something to try on the mouse
        guard report.first == spec.id, spec.isPlausible(report) else { throw MouseError.malformed(report: spec.id) }
        var report = report
        report[2] = UInt8(profile)
        return try exclusively {
            try writePreamble()
            let start = Date()
            try write(report)
            if readingBack, !unanswered.contains(key), let readBack = try? read(spec, profile: profile) {
                let range = spec.settingsRange
                guard readBack[range] == report[range] || isSame?(report, readBack) == true else {
                    throw MouseError.notApplied(report: spec.id)
                }
                return readBack
            }
            try confirm(spec.id, since: start)
            return report
        }
    }

    private func confirm(_ report: UInt8, since start: Date) throws {
        let verdict = verdict(on: report, since: start)
        DebugLog.shared.note("[\(tag)] status reply for report \(hexString([report])): \(verdict)")
        switch verdict {
        case .accepted: return
        case .rejected: throw MouseError.notApplied(report: report)
        case .silent: throw MouseError.notConfirmed(report: report)
        }
    }

    private var lastBatteryInput: [UInt8] = []

    /// Battery reports repeat every 2 seconds, so only a changed one is logged
    func logInput(_ data: [UInt8]) {
        guard DebugLog.shared.isEnabled else { return }
        let isBattery = data.count >= 2 && (data[1] == 0x40 || data[1] == 0x41)
        if isBattery, data == lastBatteryInput { return }
        if isBattery { lastBatteryInput = data }
        DebugLog.shared.traffic("EVT", device: tag, data)
    }

    func record(_ event: MouseEvent) {
        guard case .commandResult(let report, let accepted) = event else { return }
        verdictLock.withLock { verdicts[report] = (accepted, Date()) }
    }

    /// Waits for the status report the mouse sends after storing a settings report. Status
    /// reports arrive on the main run loop, which is kept turning when this is the main thread
    public func verdict(on report: UInt8, since start: Date, timeout: TimeInterval = 1.5) -> Verdict {
        let deadline = Date().addingTimeInterval(timeout * link.timeScale)
        repeat {
            if let verdict = verdictLock.withLock({ verdicts[report] }), verdict.time >= start {
                return verdict.accepted ? .accepted : .rejected
            }
            if Thread.isMainThread {
                CFRunLoopRunInMode(.defaultMode, 0.05, true)
            } else {
                pause(20_000)
            }
        } while Date() < deadline
        return .silent
    }

    /// Reads the macro stored under `number`, following it into further numbers if it is chained.
    /// Returns the raw reports, or none for an empty slot
    public func readMacro(number: Int, format: MacroFormat) throws -> [[UInt8]] {
        try exclusively {
            var reports: [[UInt8]] = []
            var next: Int? = number
            while let current = next, reports.count < MacroFormat.partLimit {
                let report = try read(.macro, profile: current)
                guard let part = format.part(from: report) else { break }
                reports.append(report)
                next = part.next
            }
            return reports
        }
    }

    /// Stores a macro's reports. Each is read back where the model allows it; otherwise the
    /// mouse's status reply has to accept it
    public func apply(macro reports: [[UInt8]], format: MacroFormat) throws {
        let id = ReadSpec.macro.id
        guard canWrite(.macro) else { throw MouseError.writeNotAllowed(report: id) }
        guard !reports.isEmpty, reports.allSatisfy({ $0.first == id && $0.count == Int($0[1]) }) else {
            throw MouseError.malformed(report: id)
        }
        try exclusively {
            for report in reports {
                try writePreamble()
                let start = Date()
                for page in format.pages(of: report, throughReceiver: !isWired) { try write(page) }
                if format.isReadable, !unanswered.contains(.macro),
                   let readBack = try? read(.macro, profile: Int(report[2])) {
                    guard format.isStored(report, in: readBack) else { throw MouseError.notApplied(report: id) }
                } else {
                    try confirm(id, since: start)
                }
            }
        }
    }

    /// Every profile's reports and every stored macro the mouse returns. A mouse without the
    /// profile report has one profile
    public func readEverything(for model: KnownModel) -> (profiles: [Int: RawReports], macros: [Int: [[UInt8]]]) {
        let all = readWhole(for: model)
        return (all.profiles, all.macros)
    }

    /// Everything the mouse holds, for a backup: read again when part of it is missing, as on a
    /// weak 2.4G link, and never returned in part
    public func readForBackup(for model: KnownModel) throws -> (profiles: [Int: RawReports], macros: [Int: [[UInt8]]]) {
        let attempts = 3
        for attempt in 1...attempts {
            let all = readWhole(for: model)
            if all.isComplete { return (all.profiles, all.macros) }
            DebugLog.shared.note("[\(tag)] incomplete read of the whole mouse, attempt \(attempt)")
            pause(500_000)
        }
        throw MouseError.incompleteRead
    }

    /// Incomplete when the profile in use returned nothing, when a profile the mouse says it has
    /// returned less than the first, or when macros stopped coming partway
    private func readWhole(for model: KnownModel) -> (profiles: [Int: RawReports], macros: [Int: [[UInt8]]], isComplete: Bool) {
        var isComplete = true
        var profiles = [1: readAll(for: model, profile: 1)]
        if profiles[1]?[.profiles] != nil {
            for profile in 2...ProfileSettings.maximumCount {
                let reports = readAll(for: model, profile: profile, remembering: false)
                if !reports.isEmpty { profiles[profile] = reports }
            }
        }
        var macros: [Int: [[UInt8]]] = [:]
        var hasReadAMacro = false
        if model.macroFormat.isReadable {
            for number in model.buttonLayout.macroNumbers.values.sorted() {
                guard let parts = try? readMacro(number: number, format: model.macroFormat) else {
                    // A mouse that returns no macro at all fails on the first
                    if hasReadAMacro { isComplete = false }
                    break
                }
                hasReadAMacro = true
                if !parts.isEmpty { macros[number] = parts }
            }
        }
        let first = profiles[1] ?? [:]
        if first.isEmpty { isComplete = false }
        if let count = first[.profiles].flatMap(ProfileSettings.init(report:))?.count, count > 1 {
            for profile in 2...count where Set(profiles[profile, default: [:]].keys) != Set(first.keys) { isComplete = false }
        }
        return (profiles, macros, isComplete)
    }

    /// Writes a checked backup: the number of profiles first, so that each one exists when its
    /// settings arrive
    public func restore(_ plan: Backup.RestorePlan, for model: KnownModel) throws {
        if let profiles = plan.profileSettings { try apply(profiles) }
        for write in plan.writes {
            try apply(
                write.report,
                as: write.key,
                profile: write.profile,
                readingBack: write.key != .buttons || model.readsButtons,
                isSame: model.holdSameSettings(as: write.key)
            )
        }
        for report in plan.macros { try apply(macro: [report], format: model.macroFormat) }
    }

    /// Puts every profile back to its defaults, lighting included, and leaves the mouse with a
    /// single profile where it has profiles. Stored macros are not erased
    public func resetEverything(for model: KnownModel) throws {
        let hasProfiles = readReport(.profiles) != nil
        for profile in 1...(hasProfiles ? ProfileSettings.maximumCount : 1) {
            let current = readAll(for: model, profile: profile, remembering: profile == 1)
            guard let reports = FactoryDefaults.reports(
                for: model,
                current: current,
                isWired: isWired,
                includingLighting: true
            ) else { throw MouseError.malformed(report: ReadSpec.dpi.id) }
            for (key, report) in reports {
                try apply(
                    report,
                    as: key,
                    profile: profile,
                    readingBack: current[key] != nil && (key != .buttons || model.readsButtons),
                    isSame: model.holdSameSettings(as: key)
                )
            }
        }
        if hasProfiles { try apply(FactoryDefaults.profiles) }
    }

    /// Switches profile or changes how many there are, then reads the result back
    @discardableResult
    public func apply(_ profiles: ProfileSettings) throws -> [UInt8] {
        guard canWrite(.profiles) else { throw MouseError.writeNotAllowed(report: ReadSpec.profiles.id) }
        guard let report = profiles.writeReport else { throw MouseError.malformed(report: ReadSpec.profiles.id) }
        return try exclusively {
            try write(report)
            let readBack = try read(.profiles)
            guard ProfileSettings(report: readBack) == profiles else {
                throw MouseError.notApplied(report: ReadSpec.profiles.id)
            }
            return readBack
        }
    }

    private func getFeature(_ id: UInt8, length: Int) throws -> [UInt8] {
        precondition(!MouseUSB.forbiddenReports.contains(id), "Reports 0x07 and 0x10 must never be read")
        let (result, report) = link.getFeature(id, length: length)
        DebugLog.shared.traffic("GET", device: tag, result == kIOReturnSuccess ? report : [id], result: result)
        guard result == kIOReturnSuccess else { throw MouseError.readFailed(report: id, code: result) }
        guard report.count == length else { throw MouseError.shortRead(report: id, got: report.count, expected: length) }
        return report
    }

    /// Reads one report. Through the 2.4G dongle the request travels over
    /// the radio and is sometimes lost or answered late, so the whole
    /// exchange is retried a few times before giving up
    private func read(_ spec: ReadSpec, profile: Int = 1) throws -> [UInt8] {
        if transport == .bluetooth { return try readOverBluetooth(spec, profile: profile) }
        let attempts = 4
        // By cable no request is lost, so a mouse that ignores two in a row will not answer
        let unacknowledgedLimit = isWired ? 2 : attempts
        let handshakePolls = 8
        var lastWasGarbled = false
        var unacknowledged = 0
        for attempt in 1...attempts {
            try requestRead(spec, profile: profile)
            lastWasGarbled = false

            var acknowledged = false
            for _ in 0..<handshakePolls where !acknowledged {
                pause(100_000)
                acknowledged = try getFeature(MouseUSB.handshakeReport, length: 8)[1] == 0x01
            }
            if !acknowledged {
                unacknowledged += 1
                if attempt == attempts || unacknowledged == unacknowledgedLimit { break }
                pause(150_000)
                continue
            }

            pause(50_000)
            var report = try getFeature(spec.id, length: spec.length)
            // The firmware sometimes leaves a stale value in the ID position
            report[0] = spec.id
            if spec.isPlausible(report, throughDongle: !isWired), spec.isAnswer(report, forProfile: profile) { return report }
            lastWasGarbled = true
            pause(150_000)
        }
        if lastWasGarbled { throw MouseError.garbled(report: spec.id) }
        throw MouseError.notAcknowledged(report: spec.id)
    }
}

extension MouseConnection {
    /// Over Bluetooth the mouse returns its version, and the settings of the profile in use
    /// in one block. It says nothing of its profiles or macros there
    fileprivate func readOverBluetooth(_ spec: ReadSpec, profile: Int) throws -> [UInt8] {
        let attempts = 3
        let request: [UInt8]
        switch spec.key {
        case .version: request = BluetoothFrame.versionRequest
        case .polling, .lighting, .dpi, .buttons: request = BluetoothFrame.settingsRequest
        case .combined, .profiles, .macro: throw MouseError.notAcknowledged(report: spec.id)
        }
        for _ in 0..<attempts {
            if let answer = ask(request) {
                let report = spec.key == .version
                    ? BluetoothFrame.versionReport(from: answer)
                    : BluetoothFrame.reports(fromSettings: answer, profile: profile)[spec.key]
                if let report { return report }
            }
            pause(150_000)
        }
        throw MouseError.notAcknowledged(report: spec.id)
    }

    private func ask(_ request: [UInt8]) -> [UInt8]? {
        precondition(BluetoothFrame.requests.contains(request), "Request not on the allowlist")
        DebugLog.shared.traffic("SET", device: tag, request, result: kIOReturnSuccess)
        let answer = link.query(request)
        DebugLog.shared.traffic("GET", device: tag, answer ?? [request[0]], result: answer == nil ? kIOReturnTimeout : kIOReturnSuccess)
        return answer
    }
}

/// Watches for mice and dongles being plugged in and removed, and delivers their
/// events (battery, DPI stage changes). Callbacks arrive on the main thread
public final class MouseMonitor {
    public var onConnect: ((MouseConnection) -> Void)?
    public var onDisconnect: ((MouseConnection) -> Void)?
    /// Called for every status report, with the model byte it carries
    public var onEvent: ((MouseConnection, UInt8, MouseEvent) -> Void)?

    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private var connections: [IOHIDDevice: MouseConnection] = [:]
    private var simulated: [MouseConnection] = []
    private let bluetooth = BluetoothWatcher()
    private var overBluetooth: [ObjectIdentifier: MouseConnection] = [:]
    private var remote: [MouseConnection] = []
    private var ledger = BridgeLedger()
    /// Reports arrive on the thread of their link, the tool asks on another
    private let ledgerLock = NSLock()

    public init() {}

    /// Mice currently connected: by cable first, then over Bluetooth. The dongle comes last,
    /// since it stays plugged in while the mouse is on Bluetooth
    public var connected: [MouseConnection] {
        let order: [MouseTransport] = [.cable, .bluetooth, .dongle]
        // The name and the time of connection keep two mice of a kind in the same order
        return (simulated + connections.values + overBluetooth.values + remote).sorted {
            (order.firstIndex(of: $0.transport)!, $0.name, $0.connectedAt) < (order.firstIndex(of: $1.transport)!, $1.name, $1.connectedAt)
        }
    }

    /// Also watches for mice connected over Bluetooth. macOS asks the user to allow Bluetooth
    /// the first time, and ends a program that was not built to ask
    public func startBluetooth() {
        bluetooth.onFound = { [weak self] link in
            DispatchQueue.main.async {
                guard let self else { return }
                let connection = MouseConnection(link: link)
                self.overBluetooth[ObjectIdentifier(link)] = connection
                DebugLog.shared.note("[\(connection.tag)] connected: \(connection.name)")
                self.onConnect?(connection)
            }
        }
        bluetooth.onLost = { [weak self] link in
            DispatchQueue.main.async {
                guard let self, let connection = self.overBluetooth.removeValue(forKey: ObjectIdentifier(link)) else { return }
                DebugLog.shared.note("[\(connection.tag)] disconnected")
                self.onDisconnect?(connection)
            }
        }
        bluetooth.onInput = { [weak self] link, bytes in
            DispatchQueue.main.async {
                guard let self, let connection = self.overBluetooth[ObjectIdentifier(link)] else { return }
                self.deliver(bytes, from: connection)
            }
        }
        bluetooth.start()
    }

    /// Answers the command-line tool, which reaches every mouse through the app. It may send
    /// them only what this app itself sends
    public func answer(_ request: BridgeRequest) -> BridgeReply {
        activity.withLock { lastRequest = Date() }
        func found(_ id: String) -> MouseConnection? {
            onMain { connected.first { $0.bridgeID == id } }
        }

        switch request {
        case .mice:
            return onMain { .mice(connected.compactMap(BridgeMouse.init), isSettled: isSettled, isBluetoothDenied: Self.isBluetoothDenied || Self.isBluetoothUnanswered) }
        case .hold(let mouse, let holder):
            guard let connection = found(mouse) else { return .refused }
            return connection.lease(to: holder) ? .sent(kIOReturnSuccess) : .busy
        case .release(let mouse, let holder):
            guard let connection = found(mouse) else { return .refused }
            connection.endLease(of: holder)
            return .sent(kIOReturnSuccess)
        case .send(let mouse, let holder, let report):
            guard let connection = found(mouse) else { return .refused }
            let isAllowed = connection.transport == .bluetooth ? BluetoothFrame.isWritable(report) : MouseConnection.maySend(report)
            guard isAllowed else { return .refused }
            guard connection.isLent(to: holder) else { return .busy }
            return .sent(connection.link.setFeature(report))
        case .get(let mouse, let holder, let id, let length):
            guard let connection = found(mouse), connection.transport != .bluetooth,
                  MouseConnection.mayRead(id), (1...Self.largestReport).contains(length) else { return .refused }
            guard connection.isLent(to: holder) else { return .busy }
            let (result, report) = connection.link.getFeature(id, length: length)
            return .got(result, report)
        case .query(let mouse, let holder, let request):
            guard let connection = found(mouse), BluetoothFrame.requests.contains(request) else { return .refused }
            guard connection.isLent(to: holder) else { return .busy }
            return .answer(connection.link.query(request))
        case .reconnect(let mouse):
            guard let connection = found(mouse) else { return .refused }
            return .sent(connection.link.reconnect())
        case .events(let mouse, let after):
            return ledgerLock.withLock { ledger.events(from: mouse, after: after) }
        }
    }

    private let activity = NSLock()
    private var lastRequest = Date()

    /// How long ago the command-line tool last asked for anything
    public var idleTime: TimeInterval { activity.withLock { Date().timeIntervalSince(lastRequest) } }

    /// Whether the tool is in the middle of an exchange with one of the mice
    public var isLent: Bool { connected.contains(where: \.isLent) }

    private static let largestReport = 256
    /// Devices already plugged in are announced a moment after the watch starts
    private static let announceTime: TimeInterval = 0.3
    private var startedAt: Date?

    /// False while the first look for mice is not over, as when macOS is still asking the
    /// user to allow Bluetooth
    /// The user answered no when macOS asked whether the app may use Bluetooth
    public static var isBluetoothDenied: Bool { CBCentralManager.authorization == .denied }

    /// macOS asked whether the app may use Bluetooth and has no answer yet
    public static var isBluetoothUnanswered: Bool { CBCentralManager.authorization == .notDetermined }

    public var isSettled: Bool {
        // No mouse comes from Bluetooth until the user has allowed it
        (Self.isBluetoothUnanswered || bluetooth.isSettled) && startedAt.map { Date().timeIntervalSince($0) > Self.announceTime } != false
    }

    /// The mice and what they sent are kept on the main thread
    private func onMain<T>(_ body: () -> T) -> T {
        Thread.isMainThread ? body() : DispatchQueue.main.sync(execute: body)
    }

    /// Adds the mice the app holds, each reached through `channel`
    public func attach(remote mice: [BridgeMouse], through channel: @escaping BridgeChannel, timeScale: Double = 1) {
        for mouse in mice {
            let link = RemoteLink(mouse: mouse, channel: channel, timeScale: timeScale)
            let connection = MouseConnection(link: link)
            link.onInput = { [weak self, weak connection] data in
                guard let self, let connection else { return }
                self.deliver(data, from: connection)
            }
            remote.append(connection)
            onConnect?(connection)
            link.startCollecting()
        }
    }

    /// Plugs in a simulated mouse, which then behaves like one found by `start`
    public func attach(_ mouse: SimulatedMouse) {
        let connection = MouseConnection(link: mouse)
        mouse.onInput = { [weak self, weak connection] data in
            guard let self, let connection else { return }
            self.deliver(data, from: connection)
        }
        simulated.append(connection)
        DebugLog.shared.note("[\(connection.tag)] connected (simulated)")
        onConnect?(connection)
        mouse.powerOn()
    }

    /// Unplugs every simulated mouse
    public func detachSimulated() {
        let gone = simulated
        simulated = []
        for connection in gone {
            (connection.link as? SimulatedMouse)?.powerOff()
            onDisconnect?(connection)
        }
    }

    /// Starts watching. Throws if macOS refuses access to HID devices
    public func start() throws {
        let wired = KnownModel.all.map(\.wiredProductID)
        let matches = (wired + [MouseUSB.dongleProductID]).map { product in
            [
                kIOHIDVendorIDKey: MouseUSB.vendorID,
                kIOHIDProductIDKey: product,
                kIOHIDPrimaryUsagePageKey: MouseUSB.configUsagePage,
                kIOHIDPrimaryUsageKey: MouseUSB.configUsage,
            ] as [String: Int]
        }
        IOHIDManagerSetDeviceMatchingMultiple(manager, matches as CFArray)
        startedAt = Date()

        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(
            manager,
            { context, _, _, device in
                Unmanaged<MouseMonitor>.fromOpaque(context!).takeUnretainedValue().added(device)
            },
            context
        )
        IOHIDManagerRegisterDeviceRemovalCallback(
            manager,
            { context, _, _, device in
                Unmanaged<MouseMonitor>.fromOpaque(context!).takeUnretainedValue().removed(device)
            },
            context
        )
        IOHIDManagerRegisterInputReportCallback(manager, { context, _, sender, _, reportID, report, length in
            guard let sender else { return }
            guard reportID == UInt32(MouseUSB.eventReport) else {
                // Not a report this app understands; kept for the debug log only
                if DebugLog.shared.isEnabled {
                    DebugLog.shared.traffic("EVT (other report)", device: "----", Array(UnsafeBufferPointer(start: report, count: length)))
                }
                return
            }
            let device = Unmanaged<IOHIDDevice>.fromOpaque(sender).takeUnretainedValue()
            // The buffer starts with the report ID; the event decoder wants the data after it
            let data = Array(UnsafeBufferPointer(start: report, count: length).dropFirst())
            Unmanaged<MouseMonitor>.fromOpaque(context!).takeUnretainedValue().received(data, from: device)
        }, context)

        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else { throw MouseError.managerOpenFailed(result) }
    }

    private func added(_ device: IOHIDDevice) {
        guard connections[device] == nil else { return }
        let connection = MouseConnection(link: USBLink(device: device))
        connections[device] = connection
        DebugLog.shared.note("[\(connection.tag)] connected: \(connection.name)")
        onConnect?(connection)
    }

    private func removed(_ device: IOHIDDevice) {
        guard let connection = connections.removeValue(forKey: device) else { return }
        DebugLog.shared.note("[\(connection.tag)] disconnected")
        onDisconnect?(connection)
    }

    private func received(_ data: [UInt8], from device: IOHIDDevice) {
        guard let connection = connections[device] else { return }
        deliver(data, from: connection)
    }

    private func deliver(_ data: [UInt8], from connection: MouseConnection) {
        connection.logInput(data)
        if let id = connection.bridgeID { ledgerLock.withLock { ledger.record(data, from: id) } }
        guard let model = MouseEvent.modelID(data: data), let event = MouseEvent(data: data) else { return }
        connection.record(event)
        onEvent?(connection, model, event)
    }
}
