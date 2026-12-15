import Foundation
import IOKit.hid

/// macOS moves the pointer further the faster the mouse moves. Games expect movement passed
/// through unchanged, so this switch turns that acceleration off and back on
@MainActor
final class PointerAcceleration: ObservableObject {
    @Published private(set) var isOff = false
    @Published var error: String?

    private static let property = "HIDMouseAcceleration" as CFString
    /// Stored as 16.16 fixed point; any negative value means no acceleration
    private static let offValue = -65536
    private static let fixedPointOne = 65536.0
    /// The value to go back to. Kept on disk so it survives the app quitting while the switch is on
    private static let savedValueKey = "pointerAccelerationToRestore"
    private static let systemSpeedKey = "com.apple.mouse.scaling"

    private let client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
    private let defaults = UserDefaults.standard

    init() {
        isOff = (current ?? 0) < 0
    }

    private var current: Int? {
        (IOHIDEventSystemClientCopyProperty(client, Self.property) as? NSNumber)?.intValue
    }

    func setOff(_ off: Bool) {
        guard off != isOff else { return }
        let target = off ? Self.offValue : valueToRestore
        if off, let current, current >= 0 { defaults.set(current, forKey: Self.savedValueKey) }
        guard IOHIDEventSystemClientSetProperty(client, Self.property, target as NSNumber), current == target else {
            error = "macOS didn't accept the change to pointer acceleration."
            return
        }
        if !off { defaults.removeObject(forKey: Self.savedValueKey) }
        isOff = off
    }

    private var valueToRestore: Int {
        if let saved = defaults.object(forKey: Self.savedValueKey) as? Int, saved >= 0 { return saved }
        let speed = defaults.double(forKey: Self.systemSpeedKey)
        return Int((speed > 0 ? speed : 1) * Self.fixedPointOne)
    }
}
