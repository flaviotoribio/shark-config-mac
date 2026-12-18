import Foundation

/// Which slot of the button report belongs to which physical button, and what each slot holds
/// when the mouse is new
public struct ButtonLayout: Equatable, Sendable {
    public struct Control: Equatable, Sendable, Identifiable {
        public let slot: Int
        public let name: String
        public var id: Int { slot }
    }

    /// The buttons a user can reassign, in the order they are listed
    public let controls: [Control]
    /// All 18 slots, in the order they are written
    public let defaults: [ButtonBinding]
    /// Some models return the slots in a different order than they accept them. For those the
    /// report is never read: the whole layout is sent each time, starting from the defaults
    public internal(set) var isReadable: Bool
    /// Models that cannot return the button report on its own but repeat it, in the order they
    /// accept it, inside the combined report
    public let isInCombinedReport: Bool
    /// The macro number each button plays, by slot. A button missing here cannot hold a macro
    public let macroNumbers: [Int: Int]

    public func macroNumber(forSlot slot: Int) -> Int? { macroNumbers[slot] }

    public func defaultBinding(forSlot slot: Int) -> ButtonBinding { defaults[slot - 1] }

    /// Whether a button report read from a mouse can come from a model with this layout. The
    /// slots a user cannot reassign must hold what this layout puts there, and no slot a user
    /// can reassign may hold the mode key, which is never on offer
    func fits(_ report: [UInt8]) -> Bool {
        guard report.count == ReadSpec.buttons.length else { return false }
        let assignable = Set(controls.map(\.slot))
        return defaults.enumerated().allSatisfy { index, binding in
            let action = report[3 + index * 3]
            if assignable.contains(index + 1) { return action != ButtonBinding.modeKeyAction }
            return binding == ButtonFunction.disabled.binding || action == binding.action
        }
    }

    /// The button report holding the default layout
    public var defaultReport: [UInt8] {
        var report = [UInt8](repeating: 0, count: ReadSpec.buttons.length)
        ReadSpec.buttons.stampHeader(on: &report)
        for (index, binding) in defaults.enumerated() {
            report.replaceSubrange((3 + index * 3)..<(6 + index * 3), with: [binding.action, binding.modifiers, binding.key])
        }
        Checksum.write(into: &report, at: ReadSpec.buttons.checksumIndex!)
        return report
    }

    /// One character per slot, in write order:
    /// L left, R right, M wheel click, F forward, B back, D DPI cycle, + DPI up, - DPI down,
    /// K mode switch, U scroll up, W scroll down, "." nothing.
    /// `macroSlots` lists the buttons that own four macro numbers each, counted from 1 in that
    /// order. Without it every button's macro number is its slot
    init(
        _ slots: String,
        controls shown: [Int],
        isReadable: Bool = false,
        isInCombinedReport: Bool = false,
        macroSlots: [Int]? = nil
    ) {
        precondition(slots.count == ButtonSettings.slotCount)
        let roles = Array(slots)
        defaults = roles.map { ButtonLayout.bindings[$0]! }
        controls = shown.map { slot in
            Control(slot: slot, name: ButtonLayout.names[roles[slot - 1]] ?? "Extra Button \(slot)")
        }
        self.isReadable = isReadable
        self.isInCombinedReport = isInCombinedReport
        let assignable = Set(controls.map(\.slot))
        let numbers = macroSlots.map { slots in slots.enumerated().map { ($1, 1 + $0 * MacroFormat.partLimit) } }
            ?? assignable.map { ($0, $0) }
        macroNumbers = Dictionary(uniqueKeysWithValues: numbers.filter { assignable.contains($0.0) })
    }

    private static let bindings: [Character: ButtonBinding] = [
        "L": ButtonFunction.leftClick.binding,
        "R": ButtonFunction.rightClick.binding,
        "M": ButtonFunction.middleClick.binding,
        "F": ButtonFunction.forward.binding,
        "B": ButtonFunction.back.binding,
        "D": ButtonFunction.dpiCycle.binding,
        "+": ButtonFunction.dpiUp.binding,
        "-": ButtonFunction.dpiDown.binding,
        "K": ButtonBinding(action: ButtonBinding.modeKeyAction),
        "U": ButtonFunction.scrollUp.binding,
        "W": ButtonFunction.scrollDown.binding,
        ".": ButtonFunction.disabled.binding,
    ]

    private static let names: [Character: String] = [
        "L": "Left Button",
        "R": "Right Button",
        "M": "Wheel Click",
        "F": "Side Button (Front)",
        "B": "Side Button (Rear)",
        "D": "DPI Button",
        "+": "DPI Up Button",
        "-": "DPI Down Button",
    ]

    // The DPI button under the mouse is listed only where the firmware lets it be reassigned
    // swift-format-ignore
    static func layout(forSlot slot: Int) -> ButtonLayout {
        switch slot {
        case 1: ButtonLayout("LRMD+-FBK.......WU", controls: [1, 2, 3, 7, 8, 5, 6])
        case 2, 5: ButtonLayout("LRMDK-FBK.......WU", controls: [1, 2, 3, 7, 8])
        case 3: ButtonLayout("LRMDK.FB........UW", controls: [1, 2, 3, 7, 8, 4], isReadable: true)
        case 4: ButtonLayout("LRM..DFB........UW", controls: [1, 2, 3, 7, 8])
        case 6: ButtonLayout("LRMDBFK.........WU", controls: [1, 2, 3, 6, 5, 4])
        case 7: ButtonLayout("LRM.FBKD........WU", controls: [1, 2, 3, 5, 6], macroSlots: [1, 2, 3, 5, 6, 8])
        case 8: ButtonLayout("LRMDK-FBK.......WU", controls: [1, 2, 3, 7, 8], macroSlots: [1, 2, 3, 7, 8])
        case 9: ButtonLayout("LRMDBFK.........WU", controls: [1, 2, 3, 6, 5], macroSlots: [1, 2, 3, 5, 6, 8])
        case 10: ButtonLayout("LRM..DFB........UW", controls: [1, 2, 3, 7, 8], macroSlots: [1, 2, 3, 7, 8])
        case 16, 18: ButtonLayout("LRMFBD..........WU", controls: [1, 2, 3, 4, 5], isInCombinedReport: true, macroSlots: [1, 2, 3, 4, 5, 6])
        case 17: ButtonLayout("LRMBFDK.........WU", controls: [1, 2, 3, 5, 4], isInCombinedReport: true, macroSlots: [1, 2, 3, 4, 5, 6])
        default: ButtonLayout("LRMDBFK.........WU", controls: [1, 2, 3, 6, 5], macroSlots: [1, 2, 3, 5, 6])
        }
    }
}
