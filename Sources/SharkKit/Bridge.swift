import Foundation
import IOKit

/// What the command-line tool asks of the app. macOS lets the app use Bluetooth where it ends a
/// command-line tool that tries, so the tool reaches a mouse on Bluetooth through the app
public enum BridgeRequest: Codable, Equatable {
    case mice
    case send(mouse: String, report: [UInt8])
    case query(mouse: String, request: [UInt8])
    /// The status reports numbered above `after`. Nil asks where the count stands
    case events(mouse: String, after: Int?)
}

public enum BridgeReply: Codable, Equatable {
    /// `isSettled` is false while the app is still looking for mice
    case mice([BridgeMouse], isSettled: Bool)
    case sent(Int32)
    case answer([UInt8]?)
    case events([[UInt8]], latest: Int)
    case refused
}

public struct BridgeMouse: Codable, Equatable {
    public let id: String
    let name: String
    let productID: Int
    let details: DeviceDetails

    init?(_ connection: MouseConnection) {
        guard let id = connection.bridgeID else { return nil }
        self.id = id
        name = connection.name
        productID = connection.productID
        details = connection.details
    }
}

public typealias BridgeChannel = (BridgeRequest) -> BridgeReply?

extension MouseConnection {
    /// Names a mouse on Bluetooth to the command-line tool
    var bridgeID: String? { link is RemoteLink ? nil : details.bluetooth?.identifier }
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

/// A mouse on Bluetooth as the command-line tool has it: every exchange goes through the app
final class RemoteLink: MouseLink {
    let productID: Int
    let name: String
    let details: DeviceDetails
    let transport = MouseTransport.bluetooth
    let timeScale: Double
    var onInput: (([UInt8]) -> Void)?

    private let id: String
    private let channel: BridgeChannel
    private var latest: Int?
    private var timer: Timer?

    private static let collectInterval: TimeInterval = 0.05

    init(mouse: BridgeMouse, channel: @escaping BridgeChannel, timeScale: Double = 1) {
        id = mouse.id
        name = mouse.name
        productID = mouse.productID
        details = mouse.details
        self.channel = channel
        self.timeScale = timeScale
    }

    deinit { timer?.invalidate() }

    func setFeature(_ report: [UInt8]) -> IOReturn {
        guard case .sent(let result) = channel(.send(mouse: id, report: report)) else { return kIOReturnNotResponding }
        return result
    }

    func getFeature(_ id: UInt8, length: Int) -> (result: IOReturn, report: [UInt8]) { (kIOReturnUnsupported, []) }

    func reconnect() -> IOReturn { kIOReturnUnsupported }

    func query(_ request: [UInt8]) -> [UInt8]? {
        guard case .answer(let answer) = channel(.query(mouse: id, request: request)) else { return nil }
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
    /// Waiting for an answer in a mode of its own keeps timers from asking again meanwhile
    private static let replyMode = "SharkConfigBridgeReply" as CFString
    private static let timeout: CFTimeInterval = 4

    private let handler: (BridgeRequest) -> BridgeReply
    private var port: CFMessagePort?

    /// Nil when another process already answers on the port. Requests arrive on the main thread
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
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMessagePortCreateRunLoopSource(nil, port, 0), .commonModes)
    }

    deinit {
        if let port { CFMessagePortInvalidate(port) }
    }

    /// Nil when no app answers
    public static func ask(_ request: BridgeRequest) -> BridgeReply? {
        guard let remote = CFMessagePortCreateRemote(nil, name as CFString), let data = try? JSONEncoder().encode(request) else { return nil }
        defer { CFMessagePortInvalidate(remote) }
        var reply: Unmanaged<CFData>?
        let status = CFMessagePortSendRequest(remote, 0, data as CFData, timeout, timeout, replyMode, &reply)
        guard status == kCFMessagePortSuccess, let reply = reply?.takeRetainedValue() else { return nil }
        return try? JSONDecoder().decode(BridgeReply.self, from: reply as Data)
    }
}
