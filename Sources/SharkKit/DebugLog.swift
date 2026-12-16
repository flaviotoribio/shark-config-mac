import Foundation

/// A record of everything exchanged with the mouse, kept in memory while switched on, for
/// working out what a mouse this app was not tested with does
public final class DebugLog: @unchecked Sendable {
    public static let shared = DebugLog()

    static let lineLimit = 50_000
    private let lock = NSLock()
    private var lines: [String] = []
    private var dropped = 0
    private var isOn = false
    private var startedAt = Date()

    /// Switching it on starts an empty log
    public var isEnabled: Bool {
        get { lock.withLock { isOn } }
        set {
            lock.withLock {
                if newValue, !isOn {
                    lines = []
                    dropped = 0
                    startedAt = Date()
                }
                isOn = newValue
            }
        }
    }

    public var isEmpty: Bool { lock.withLock { lines.isEmpty } }

    /// One line, stamped with the seconds since the log was switched on
    public func note(_ message: @autoclosure () -> String) {
        lock.withLock {
            guard isOn else { return }
            if lines.count >= Self.lineLimit {
                lines.removeFirst(1000)
                dropped += 1000
            }
            let stamp = String(format: "%9.3f  ", Date().timeIntervalSince(startedAt))
            let text = message()
            lines.append(stamp + text.replacingOccurrences(of: "\n", with: "\n" + String(repeating: " ", count: stamp.count)))
        }
    }

    /// A line of bytes going to or coming from a device
    func traffic(_ direction: String, device: String, _ bytes: [UInt8], result: Int32? = nil) {
        func line() -> String {
            let failure = result.flatMap { $0 == 0 ? nil : String(format: "  FAILED 0x%08x", UInt32(bitPattern: $0)) } ?? ""
            return "[\(device)] \(direction) \(hexString(bytes))\(failure)"
        }
        note(line())
    }

    public var text: String {
        lock.withLock {
            let header = dropped > 0 ? ["(\(dropped) earlier lines dropped)"] : []
            return (header + lines).joined(separator: "\n") + "\n"
        }
    }
}
