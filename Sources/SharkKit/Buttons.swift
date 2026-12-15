import Foundation

/// What a button does, as the three bytes the mouse stores for it
public struct ButtonBinding: Hashable, Sendable {
    public var action: UInt8
    public var modifiers: UInt8
    public var key: UInt8

    static let keyboardAction: UInt8 = 0x11
    static let macroAction: UInt8 = 0x12
    static let modeKeyAction: UInt8 = 0x3c

    public init(action: UInt8, modifiers: UInt8 = 0, key: UInt8 = 0) {
        self.action = action
        self.modifiers = modifiers
        self.key = key
    }

    public static func keyboard(_ key: KeyboardKey, modifiers: KeyModifiers = []) -> ButtonBinding {
        ButtonBinding(action: keyboardAction, modifiers: modifiers.rawValue, key: key.usage)
    }

    public static func macro(number: Int) -> ButtonBinding {
        ButtonBinding(action: macroAction, key: UInt8(number))
    }

    public var isUnset: Bool { action == 0 }
    public var isMacro: Bool { action == Self.macroAction }
    /// The switch between cable, 2.4G and Bluetooth; it must never be reassigned
    public var isModeKey: Bool { action == Self.modeKeyAction }
    public var function: ButtonFunction? { ButtonFunction.allCases.first { $0.binding == self } }
    public var keyboardKey: KeyboardKey? { action == Self.keyboardAction ? KeyboardKey(usage: key) : nil }
    public var keyModifiers: KeyModifiers { action == Self.keyboardAction ? KeyModifiers(rawValue: modifiers) : [] }

    public var name: String {
        if isUnset { return "Not Set" }
        if isModeKey { return "Mode Key" }
        if let function { return function.name }
        if isMacro { return "Macro" }
        if action == Self.keyboardAction {
            let keyName = keyboardKey?.name ?? String(format: "Key 0x%02X", key)
            return (keyModifiers.names + [keyName]).joined(separator: " + ")
        }
        return String(format: "Unknown Action 0x%02X", action)
    }
}

/// The preset functions a button can be given
public enum ButtonFunction: CaseIterable, Sendable {
    case leftClick, rightClick, middleClick, forward, back, doubleClick, fireButton
    case scrollUp, scrollDown, tiltLeft, tiltRight
    case dpiCycle, dpiUp, dpiDown, sniper
    case playPause, nextTrack, previousTrack, stop, mute, volumeUp, volumeDown
    case lightingCycle, profileCycle, profileUp, profileDown
    case disabled

    public var binding: ButtonBinding {
        switch self {
        case .disabled: ButtonBinding(action: 0x01)
        case .leftClick: ButtonBinding(action: 0x02)
        case .rightClick: ButtonBinding(action: 0x03)
        case .middleClick: ButtonBinding(action: 0x04)
        case .back: ButtonBinding(action: 0x05)
        case .forward: ButtonBinding(action: 0x06)
        case .doubleClick: ButtonBinding(action: 0x07)
        case .fireButton: ButtonBinding(action: 0x08)
        case .scrollUp: ButtonBinding(action: 0x09)
        case .scrollDown: ButtonBinding(action: 0x0a)
        case .tiltLeft: ButtonBinding(action: 0x0b)
        case .tiltRight: ButtonBinding(action: 0x0c)
        case .dpiCycle: ButtonBinding(action: 0x0d)
        case .dpiUp: ButtonBinding(action: 0x0e)
        case .dpiDown: ButtonBinding(action: 0x0f)
        case .sniper: ButtonBinding(action: 0x10, key: 0x03)
        case .previousTrack: ButtonBinding(action: 0x16)
        case .nextTrack: ButtonBinding(action: 0x17)
        case .playPause: ButtonBinding(action: 0x18)
        case .stop: ButtonBinding(action: 0x19)
        case .mute: ButtonBinding(action: 0x1a)
        case .volumeUp: ButtonBinding(action: 0x1b)
        case .volumeDown: ButtonBinding(action: 0x1c)
        case .lightingCycle: ButtonBinding(action: 0x29, key: 0x03)
        case .profileCycle: ButtonBinding(action: 0x34)
        case .profileUp: ButtonBinding(action: 0x35)
        case .profileDown: ButtonBinding(action: 0x36)
        }
    }

    public var name: String {
        switch self {
        case .disabled: "Disabled"
        case .leftClick: "Left Click"
        case .rightClick: "Right Click"
        case .middleClick: "Middle Click"
        case .back: "Back"
        case .forward: "Forward"
        case .doubleClick: "Double Click"
        case .fireButton: "Rapid Fire"
        case .scrollUp: "Scroll Up"
        case .scrollDown: "Scroll Down"
        case .tiltLeft: "Tilt Left"
        case .tiltRight: "Tilt Right"
        case .dpiCycle: "DPI Cycle"
        case .dpiUp: "DPI Up"
        case .dpiDown: "DPI Down"
        case .sniper: "Sniper (Low DPI While Held)"
        case .previousTrack: "Previous Track"
        case .nextTrack: "Next Track"
        case .playPause: "Play / Pause"
        case .stop: "Stop"
        case .mute: "Mute"
        case .volumeUp: "Volume Up"
        case .volumeDown: "Volume Down"
        case .lightingCycle: "Lighting Cycle"
        case .profileCycle: "Profile Cycle"
        case .profileUp: "Next Profile"
        case .profileDown: "Previous Profile"
        }
    }

    public enum Group: String, CaseIterable, Sendable {
        case mouse = "Mouse", dpi = "DPI", media = "Media", device = "Device"
    }

    public var group: Group {
        switch self {
        case .leftClick, .rightClick, .middleClick, .forward, .back, .doubleClick, .fireButton,
             .scrollUp, .scrollDown, .tiltLeft, .tiltRight: .mouse
        case .dpiCycle, .dpiUp, .dpiDown, .sniper: .dpi
        case .playPause, .nextTrack, .previousTrack, .stop, .mute, .volumeUp, .volumeDown: .media
        case .lightingCycle, .profileCycle, .profileUp, .profileDown, .disabled: .device
        }
    }
}

/// Raw values are the bits of the modifier byte
public struct KeyModifiers: OptionSet, Hashable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let control = KeyModifiers(rawValue: 0x01)
    public static let shift = KeyModifiers(rawValue: 0x02)
    public static let option = KeyModifiers(rawValue: 0x04)
    public static let command = KeyModifiers(rawValue: 0x08)

    public static let all: [(modifier: KeyModifiers, name: String)] = [
        (.control, "Control"),
        (.option, "Option"),
        (.shift, "Shift"),
        (.command, "Command"),
    ]

    public var names: [String] { Self.all.filter { contains($0.modifier) }.map(\.name) }
}

/// A key the mouse can type, by its USB keyboard usage code
public struct KeyboardKey: Hashable, Sendable, Identifiable {
    public let usage: UInt8
    public let name: String
    public var id: UInt8 { usage }

    public init?(usage: UInt8) {
        guard let key = Self.all.first(where: { $0.usage == usage }) else { return nil }
        self = key
    }

    private init(_ usage: UInt8, _ name: String) {
        self.usage = usage
        self.name = name
    }

    public static let all: [KeyboardKey] = letters + digits + functionKeys + others

    private static let letters: [KeyboardKey] = (0..<26).map { offset in
        KeyboardKey(UInt8(0x04 + offset), String(UnicodeScalar(UInt8(65 + offset))))
    }
    private static let digits: [KeyboardKey] = (0..<10).map { offset in
        KeyboardKey(UInt8(0x1e + offset), String((offset + 1) % 10))
    }
    private static let functionKeys: [KeyboardKey] = (0..<12).map { offset in
        KeyboardKey(UInt8(0x3a + offset), "F\(offset + 1)")
    }
    private static let others: [KeyboardKey] = [
        KeyboardKey(0x28, "Return"),
        KeyboardKey(0x29, "Escape"),
        KeyboardKey(0x2a, "Delete"),
        KeyboardKey(0x2b, "Tab"),
        KeyboardKey(0x2c, "Space"),
        KeyboardKey(0x2d, "-"),
        KeyboardKey(0x2e, "="),
        KeyboardKey(0x2f, "["),
        KeyboardKey(0x30, "]"),
        KeyboardKey(0x31, "\\"),
        KeyboardKey(0x33, ";"),
        KeyboardKey(0x34, "'"),
        KeyboardKey(0x35, "`"),
        KeyboardKey(0x36, ","),
        KeyboardKey(0x37, "."),
        KeyboardKey(0x38, "/"),
        KeyboardKey(0x4a, "Home"),
        KeyboardKey(0x4b, "Page Up"),
        KeyboardKey(0x4c, "Forward Delete"),
        KeyboardKey(0x4d, "End"),
        KeyboardKey(0x4e, "Page Down"),
        KeyboardKey(0x4f, "Right Arrow"),
        KeyboardKey(0x50, "Left Arrow"),
        KeyboardKey(0x51, "Down Arrow"),
        KeyboardKey(0x52, "Up Arrow"),
    ]
}

public struct ButtonSlot: Equatable, Sendable, Identifiable {
    /// 1 to 18
    public let slot: Int
    public let binding: ButtonBinding
    public var id: Int { slot }
}

public struct ButtonSettings: Equatable, Sendable {
    public static let slotCount = 18
    private static let firstSlotIndex = 3

    public let slots: [ButtonSlot]
    public let checksumOK: Bool

    public init?(report d: [UInt8]) {
        guard d.count >= ReadSpec.buttons.length else { return nil }
        slots = (0..<Self.slotCount).map { i in
            let at = Self.firstSlotIndex + i * 3
            return ButtonSlot(slot: i + 1, binding: ButtonBinding(action: d[at], modifiers: d[at + 1], key: d[at + 2]))
        }
        checksumOK = Checksum.matches(d, at: ReadSpec.buttons.checksumIndex!)
    }

    public func binding(forSlot slot: Int) -> ButtonBinding? {
        slots.first { $0.slot == slot }?.binding
    }

    public enum ChangeError: Error, Equatable {
        case notAButtonReport
        case slotNotAssignable
        case wouldRemoveLastLeftClick
    }

    /// The button report read from the mouse with one control reassigned.
    /// A change that would leave no button with Left Click is refused, since
    /// it could not be undone with the mouse itself
    public static func writeReport(
        basedOn original: [UInt8],
        assigning binding: ButtonBinding,
        toSlot slot: Int,
        layout: ButtonLayout
    ) -> Result<[UInt8], ChangeError> {
        let spec = ReadSpec.buttons
        guard original.count == spec.length, original[0] == spec.id, let current = ButtonSettings(report: original)
        else { return .failure(.notAButtonReport) }
        guard layout.controls.contains(where: { $0.slot == slot }),
              !binding.isModeKey,
              !binding.isUnset,
              current.binding(forSlot: slot)?.isModeKey == false,
              !binding.isMacro || layout.macroNumber(forSlot: slot) == Int(binding.key)
        else { return .failure(.slotNotAssignable) }

        var d = original
        spec.stampHeader(on: &d)
        let at = firstSlotIndex + (slot - 1) * 3
        d[at] = binding.action
        d[at + 1] = binding.modifiers
        d[at + 2] = binding.key
        Checksum.write(into: &d, at: spec.checksumIndex!)

        let leftClick = ButtonFunction.leftClick.binding
        let updated = ButtonSettings(report: d)
        guard layout.controls.contains(where: { updated?.binding(forSlot: $0.slot) == leftClick }) else {
            return .failure(.wouldRemoveLastLeftClick)
        }
        return .success(d)
    }
}
