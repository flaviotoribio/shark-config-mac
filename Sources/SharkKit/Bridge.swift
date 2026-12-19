import Foundation
import IOKit

/// What the command-line tool asks of the app. Every mouse is reached through the app: two
/// programs talking to one mouse mix up each other's answers, and macOS lets only the app
/// use Bluetooth
public enum BridgeRequest: Codable, Equatable {
    case mice
    /// Around each exchange, so that the app's own and those of other runs of the tool wait
    /// until it is over. `holder` names the run, and only the run that has the mouse is let
    /// through to it. Asking again while holding it keeps the turn
    case hold(mouse: String, holder: String)
    case release(mouse: String, holder: String)
    case send(mouse: String, holder: String, report: [UInt8])
    case get(mouse: String, holder: String, id: UInt8, length: Int)
    case reconnect(mouse: String)
    case query(mouse: String, holder: String, request: [UInt8])
    /// The status reports numbered above `after`. Nil asks where the count stands
    case events(mouse: String, after: Int?)
}

public enum BridgeReply: Codable, Equatable {
    /// `isSettled` is false while the app is still looking for mice
    /// `isBluetoothDenied` also while macOS still waits for the user's answer
    case mice([BridgeMouse], isSettled: Bool, isBluetoothDenied: Bool)
    case sent(Int32)
    case got(Int32, [UInt8])
    case answer([UInt8]?)
    case events([[UInt8]], latest: Int)
    /// Someone else has the mouse for now; ask again
    case busy
    case refused
}

public struct BridgeMouse: Codable, Equatable {
    public let id: String
    let name: String
    let productID: Int
    let transport: MouseTransport
    let details: DeviceDetails

    public var isOnCable: Bool { transport == .cable }

    init?(_ connection: MouseConnection) {
        guard let id = connection.bridgeID else { return nil }
        self.id = id
        transport = connection.transport
        name = connection.name
        productID = connection.productID
        details = connection.details
    }
}

public typealias BridgeChannel = (BridgeRequest) -> BridgeReply?

extension MouseConnection {
    /// Names a mouse to the command-line tool for as long as it stays connected
    var bridgeID: String? { link is RemoteLink ? nil : String(UInt(bitPattern: ObjectIdentifier(self).hashValue), radix: 16) }
}

/// The status reports each mouse sent, numbered for the tool to collect
struct BridgeLedger {
    private struct Entry {
        var latest = 0
        var recent: [(number: Int, data: [UInt8])] = []
        var battery: [UInt8]?
    }

    private var entries: [String: Entry] = [:]
    private static let kept = 32

    mutating func record(_ data: [UInt8], from mouse: String) {
        var entry = entries[mouse] ?? Entry()
        entry.latest += 1
        entry.recent = Array((entry.recent + [(entry.latest, data)]).suffix(Self.kept))
        if case .battery = MouseEvent(data: data) { entry.battery = data }
        entries[mouse] = entry
    }

    /// A tool that just arrived gets the battery level only: an older status reply would
    /// pass for the answer to a write it is about to make
    func events(from mouse: String, after: Int?) -> BridgeReply {
        let entry = entries[mouse] ?? Entry()
        guard let after else { return .events([entry.battery].compactMap { $0 }, latest: entry.latest) }
        return .events(entry.recent.filter { $0.number > after }.map(\.data), latest: entry.latest)
    }
}

/// A mouse as the command-line tool has it: every exchange goes through the app
final class RemoteLink: MouseLink {
    let productID: Int
    let name: String
    let details: DeviceDetails
    let transport: MouseTransport
    let timeScale: Double
    var onInput: (([UInt8]) -> Void)?

    private let id: String
    private let channel: BridgeChannel
    private var latest: Int?
    private var timer: Timer?

    private let holder = UUID().uuidString

    private static let collectInterval: TimeInterval = 0.05
    /// Long enough for a queue of whole backups and restores ahead of this run
    private static let holdTimeout: TimeInterval = 300
    /// How long the app may leave the question unanswered, as it does while it quits
    private static let silenceLimit: TimeInterval = 3
    private static let holdRetry: useconds_t = 5_000
    /// A long pause between two reports must not look like a run that died
    private static let heartbeat: TimeInterval = 0.5
    private var heartbeat: DispatchSourceTimer?

    init(mouse: BridgeMouse, channel: @escaping BridgeChannel, timeScale: Double = 1) {
        id = mouse.id
        name = mouse.name
        productID = mouse.productID
        transport = mouse.transport
        details = mouse.details
        self.channel = channel
        self.timeScale = timeScale
    }

    deinit { timer?.invalidate() }

    func setFeature(_ report: [UInt8]) -> IOReturn {
        guard case .sent(let result) = channel(.send(mouse: id, holder: holder, report: report)) else { return kIOReturnNotResponding }
        return result
    }

    func getFeature(_ id: UInt8, length: Int) -> (result: IOReturn, report: [UInt8]) {
        guard case .got(let result, let report) = channel(.get(mouse: self.id, holder: holder, id: id, length: length)) else { return (kIOReturnNotResponding, []) }
        return (result, report)
    }

    func reconnect() -> IOReturn {
        guard case .sent(let result) = channel(.reconnect(mouse: id)) else { return kIOReturnNotResponding }
        return result
    }

    /// Waits for the mouse to be free. What it sent meanwhile is collected first, so that an
    /// older status reply is not taken for the answer to a write that follows
    func beginExchange() {
        waitForTurn()
        let beat = DispatchSource.makeTimerSource(queue: .global())
        beat.schedule(deadline: .now() + Self.heartbeat, repeating: Self.heartbeat)
        beat.setEventHandler { [weak self] in _ = self?.hasTurn() }
        beat.resume()
        heartbeat = beat
        collect()
    }

    /// Waits while others have the mouse, however many they are. Without its turn the app lets
    /// nothing through, so the exchange then fails instead of mixing with another
    private func waitForTurn() {
        let start = Date()
        var lastAnswer = start
        while Date().timeIntervalSince(start) < Self.holdTimeout {
            switch channel(.hold(mouse: id, holder: holder)) {
            case .busy: lastAnswer = Date()
            case nil where Date().timeIntervalSince(lastAnswer) < Self.silenceLimit: break
            default: return
            }
            usleep(Self.holdRetry)
        }
    }

    private func hasTurn() -> Bool {
        if case .sent = channel(.hold(mouse: id, holder: holder)) { return true }
        return false
    }

    func endExchange() {
        heartbeat?.cancel()
        heartbeat = nil
        _ = channel(.release(mouse: id, holder: holder))
    }

    func query(_ request: [UInt8]) -> [UInt8]? {
        guard case .answer(let answer) = channel(.query(mouse: id, holder: holder, request: request)) else { return nil }
        return answer
    }

    /// Status reports reach the app, so they are fetched from it
    func startCollecting() {
        collect()
        timer = Timer.scheduledTimer(withTimeInterval: Self.collectInterval * timeScale, repeats: true) { [weak self] _ in self?.collect() }
    }

    private func collect() {
        guard case .events(let events, let latest) = channel(.events(mouse: id, after: latest)) else { return }
        self.latest = latest
        events.forEach { onInput?($0) }
    }
}

/// The named local port the app answers the command-line tool on
public final class BridgePort {
    private static let name = "io.github.flaviotoribio.shark-config.bridge"
    /// What the tool starts the app with when none is open
    public static let windowlessArgument = "--serve"
    /// Waiting for an answer in a mode of its own keeps timers from asking again meanwhile
    private static let replyMode = "SharkConfigBridgeReply" as CFString
    /// A message the app could not be handed is sent again; every message can safely repeat
    /// No app at all is told apart at once: the port is not there
    private static let asking = NSLock()
    private static let deliveryAttempts = 5
    private static let deliveryRetry: useconds_t = 20_000
    /// Longer than the app may make the tool wait for a mouse it is using itself
    private static let timeout: CFTimeInterval = 15

    private let handler: (BridgeRequest) -> BridgeReply
    private var port: CFMessagePort?

    /// Nil when another process already answers on the port. Requests arrive on a thread of
    /// their own, so one that waits for the mouse does not hold up the window
    public init?(handler: @escaping (BridgeRequest) -> BridgeReply) {
        self.handler = handler
        var context = CFMessagePortContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil
        )
        let callback: CFMessagePortCallBack = { _, _, data, info in
            guard let info, let data, let request = try? JSONDecoder().decode(BridgeRequest.self, from: data as Data) else { return nil }
            let port = Unmanaged<BridgePort>.fromOpaque(info).takeUnretainedValue()
            guard let reply = try? JSONEncoder().encode(port.handler(request)) else { return nil }
            return Unmanaged.passRetained(reply as CFData)
        }
        guard let port = CFMessagePortCreateLocal(nil, Self.name as CFString, callback, &context, nil) else { return nil }
        self.port = port
        let source = CFMessagePortCreateRunLoopSource(nil, port, 0)
        let thread = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .defaultMode)
            CFRunLoopRun()
        }
        thread.name = "bridge"
        thread.start()
    }

    deinit {
        if let port { CFMessagePortInvalidate(port) }
    }

    /// Nil when no app answers
    public static func ask(_ request: BridgeRequest) -> BridgeReply? {
        guard let data = try? JSONEncoder().encode(request) else { return nil }
        // A process has one port to the app, whichever thread asks, and closing it under
        // another thread's question loses that question
        asking.lock()
        defer { asking.unlock() }
        for attempt in 1...deliveryAttempts {
            if attempt > 1 { usleep(deliveryRetry) }
            guard let remote = CFMessagePortCreateRemote(nil, name as CFString) else { continue }
            defer { CFMessagePortInvalidate(remote) }
            var reply: Unmanaged<CFData>?
            let status = CFMessagePortSendRequest(remote, 0, data as CFData, timeout, timeout, replyMode, &reply)
            if status == kCFMessagePortSuccess, let reply = reply?.takeRetainedValue() {
                return try? JSONDecoder().decode(BridgeReply.self, from: reply as Data)
            }
            // The app took the message and did not answer in time: asking again would not help
            if status == kCFMessagePortReceiveTimeout { return nil }
        }
        return nil
    }
}
