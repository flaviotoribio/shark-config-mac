import Foundation

/// A recorded sequence of key, button and pointer events that the mouse plays back by itself
public struct Macro: Equatable, Sendable {
    public enum Playback: Equatable, Sendable {
        case times(Int)
        case untilAnyButton
        case whileHeld
    }

    public enum Input: Hashable, Sendable {
        case key(KeyboardKey)
        case mouse(MouseButton)
        /// Moves the pointer. Only some models store it
        case move(dx: Int, dy: Int)

        static let moveCode: UInt8 = 0xf6

        var code: UInt8 {
            switch self {
            case .key(let key): key.usage
            case .mouse(let button): button.rawValue
            case .move: Self.moveCode
            }
        }

        init?(code: UInt8) {
            if let button = MouseButton(rawValue: code) {
                self = .mouse(button)
            } else if let key = KeyboardKey(usage: code) {
                self = .key(key)
            } else {
                return nil
            }
        }

        public var isMove: Bool {
            if case .move = self { true } else { false }
        }

        public var name: String {
            switch self {
            case .key(let key): key.name
            case .mouse(let button): button.name
            case .move: "Move Pointer"
            }
        }
    }

    public enum MouseButton: UInt8, CaseIterable, Sendable {
        case left = 0xf1, right, middle, back, forward

        public var name: String {
            switch self {
            case .left: "Left Click"
            case .right: "Right Click"
            case .middle: "Middle Click"
            case .back: "Back Button"
            case .forward: "Forward Button"
            }
        }
    }

    public struct Step: Equatable, Sendable {
        public var input: Input
        /// Ignored for a pointer move
        public var isPress: Bool
        /// The pause that goes with this event, in milliseconds
        public var delay: Int

        public init(input: Input, isPress: Bool, delay: Int) {
            self.input = input
            self.isPress = isPress
            self.delay = delay
        }
    }

    public var playback: Playback
    public var steps: [Step]

    public init(playback: Playback = .times(1), steps: [Step] = []) {
        self.playback = playback
        self.steps = steps
    }
}

/// How one group of models stores macros in report 09
public struct MacroFormat: Equatable, Sendable {
    public enum Waits: Equatable, Sendable {
        /// Steps of 10 ms; a wait over 1270 ms adds a count of 200 ms blocks
        case tenMilliseconds
        /// Single milliseconds; a wait of 128 ms or more adds a count of 100 ms blocks.
        /// `odd` models always set the lowest bit
        case milliseconds(minimum: Int, odd: Bool)
    }

    let reportLength: Int
    let waits: Waits
    /// How many waits long enough to need a block count one macro can hold, where there is a cap
    let longWaitLimit: Int?
    /// A macro too long for one report continues in the next macro number. These models also
    /// store pointer moves
    public let chains: Bool
    /// Whether the mouse returns a stored macro. Where it does not, a write is confirmed by the
    /// mouse's status reply
    public let isReadable: Bool

    static let stepCapacity = 100
    /// A chained part stops here to leave room for the link to the next part
    static let chainedCapacity = 98
    /// Each button owns this many consecutive macro numbers
    static let partLimit = 4
    private static let releaseFlag: UInt8 = 0x80
    private static let longWaitMarker: UInt8 = 0x03
    private static let linkMarker: UInt8 = 0xfe
    private static let longestShortWait = (tens: 1270, single: 127)
    private static let blockLength = (tens: 200, single: 100)

    private enum Layout {
        static let number = 2
        static let playback = 3
        static let repeatCount = 7
        static let firstSummed = 3
    }
    private var countIndex: Int { reportLength - 103 }
    private var stepsIndex: Int { countIndex + 1 }
    private var checksumIndex: Int { reportLength - 2 }

    init(reportLength: Int, waits: Waits, longWaitLimit: Int? = nil, chains: Bool, isReadable: Bool) {
        self.reportLength = reportLength
        self.waits = waits
        self.longWaitLimit = longWaitLimit
        self.chains = chains
        self.isReadable = isReadable
    }

    public static let standard = MacroFormat(reportLength: 0x83, waits: .tenMilliseconds, chains: false, isReadable: true)

    static func format(forSlot slot: Int) -> MacroFormat {
        switch slot {
        case 3, 4: standard
        case 1, 2: MacroFormat(reportLength: 0x83, waits: .tenMilliseconds, longWaitLimit: 10, chains: false, isReadable: false)
        case 10: MacroFormat(reportLength: 0x83, waits: .tenMilliseconds, chains: false, isReadable: false)
        case 5: MacroFormat(
            reportLength: 0x83,
            waits: .milliseconds(minimum: 2, odd: true),
            longWaitLimit: 10,
            chains: false,
            isReadable: false
        )
        case 6: MacroFormat(reportLength: 0x83, waits: .milliseconds(minimum: 1, odd: false), chains: false, isReadable: false)
        case 7, 8, 13: MacroFormat(
            reportLength: 0x6f,
            waits: .milliseconds(minimum: slot == 13 ? 1 : 2, odd: false),
            chains: true,
            isReadable: false
        )
        default: MacroFormat(
            reportLength: 0x83,
            waits: .milliseconds(minimum: 1, odd: false),
            chains: true,
            isReadable: (16...18).contains(slot)
        )
        }
    }

    public var waitRange: ClosedRange<Int> {
        switch waits {
        case .tenMilliseconds: 10...50_000
        case .milliseconds(let minimum, _): minimum...25_599
        }
    }

    public var waitStep: Int { waits == .tenMilliseconds ? 10 : 1 }
    public var storesPointerMoves: Bool { chains }
    public var capacity: Int { chains ? Self.chainedCapacity * Self.partLimit : Self.stepCapacity }

    /// The wait the mouse will actually store for a step
    public func storedWait(_ delay: Int) -> Int {
        let clamped = min(max(delay, waitRange.lowerBound), waitRange.upperBound)
        switch waits {
        case .tenMilliseconds:
            return clamped / 10 * 10
        case .milliseconds(let minimum, let odd):
            guard clamped > Self.longestShortWait.single else { return odd ? clamped | 1 : clamped }
            let remainder = max(clamped % Self.blockLength.single, minimum)
            return clamped / Self.blockLength.single * Self.blockLength.single + (odd ? remainder | 1 : remainder)
        }
    }

    private func isLong(_ wait: Int) -> Bool {
        wait > (waits == .tenMilliseconds ? Self.longestShortWait.tens : Self.longestShortWait.single)
    }

    /// The bytes of one step and how many entries it adds to the step count
    func encode(_ step: Macro.Step) -> (bytes: [UInt8], count: Int) {
        let wait = storedWait(step.delay)
        let unit = waitStep
        let block = waits == .tenMilliseconds ? Self.blockLength.tens : Self.blockLength.single
        let long = isLong(wait)
        let first = UInt8((long ? wait % block : wait) / unit)
        let tail = long ? [UInt8(wait / block), Self.longWaitMarker] : []
        if case .move(let dx, let dy) = step.input {
            let x = UInt16(truncatingIfNeeded: dx)
            let y = UInt16(truncatingIfNeeded: dy)
            let bytes = [first, Macro.Input.moveCode, UInt8(x >> 8), UInt8(x & 0xff), UInt8(y >> 8), UInt8(y & 0xff)]
            return (bytes + tail, long ? 4 : 3)
        }
        return ([first | (step.isPress ? 0 : Self.releaseFlag), step.input.code] + tail, long ? 2 : 1)
    }

    public func usedBytes(_ macro: Macro) -> Int {
        macro.steps.reduce(0) { $0 + encode($1).bytes.count }
    }

    public func fits(_ macro: Macro) -> Bool {
        reports(for: macro, number: 1) != nil
    }

    /// The reports that store the macro, the first under `number` and any further parts under
    /// the numbers after it. Nil if the macro is empty, too long or holds a step this format
    /// cannot store
    public func reports(for macro: Macro, number: Int) -> [[UInt8]]? {
        guard !macro.steps.isEmpty,
              number >= 1,
              chains || !macro.steps.contains(where: \.input.isMove)
        else { return nil }
        if let longWaitLimit {
            let longWaits = macro.steps.filter { isLong(storedWait($0.delay)) }
            guard longWaits.count <= longWaitLimit else { return nil }
        }

        var parts: [(bytes: [UInt8], count: Int)] = [([], 0)]
        for step in macro.steps {
            let encoded = encode(step)
            let room = chains ? Self.chainedCapacity : Self.stepCapacity
            if parts[parts.count - 1].bytes.count + encoded.bytes.count > room {
                guard chains, parts.count < Self.partLimit else { return nil }
                parts[parts.count - 1].bytes += [UInt8(number + parts.count), Self.linkMarker]
                parts[parts.count - 1].count += 1
                parts.append(([], 0))
            }
            parts[parts.count - 1].bytes += encoded.bytes
            parts[parts.count - 1].count += encoded.count
        }

        return parts.enumerated().map { index, part in
            var d = [UInt8](repeating: 0, count: reportLength)
            d[0] = ReadSpec.macro.id
            d[1] = UInt8(reportLength)
            d[Layout.number] = UInt8(number + index)
            if index == 0 {
                switch macro.playback {
                case .times(let count):
                    d[Layout.playback] = 0
                    d[Layout.repeatCount] = UInt8(min(max(count, 1), 255))
                case .untilAnyButton:
                    d[Layout.playback] = 1
                    d[Layout.repeatCount] = 1
                case .whileHeld:
                    d[Layout.playback] = 2
                    d[Layout.repeatCount] = 1
                }
            }
            d[countIndex] = UInt8(part.count)
            d.replaceSubrange(stepsIndex..<(stepsIndex + part.bytes.count), with: part.bytes)
            return writable(d)
        }
    }

    /// The mouse returns the checksum with its bytes the other way round, so a report read from
    /// it gets a fresh one before it is sent again
    func writable(_ report: [UInt8]) -> [UInt8] {
        var d = report
        let sum = d[Layout.firstSummed..<checksumIndex].reduce(0) { $0 &+ UInt16($1) }
        d[checksumIndex] = UInt8(sum >> 8)
        d[checksumIndex + 1] = UInt8(sum & 0xff)
        return d
    }

    /// What one stored report holds: its steps, and the macro number it continues in, if any
    struct Part: Equatable {
        var playback: Macro.Playback
        var steps: [Macro.Step]
        var next: Int?
    }

    /// Nil for a report that holds no macro
    func part(from d: [UInt8]) -> Part? {
        guard d.count == reportLength, d[0] == ReadSpec.macro.id, d[countIndex] != 0xff else { return nil }
        let unit = waitStep
        let block = waits == .tenMilliseconds ? Self.blockLength.tens : Self.blockLength.single
        var remaining = Int(d[countIndex])
        var at = stepsIndex
        var part = Part(playback: .times(1), steps: [], next: nil)
        while remaining > 0, at + 1 < checksumIndex {
            if d[at + 1] == Self.linkMarker {
                part.next = Int(d[at])
                break
            }
            let isMove = chains && d[at + 1] == Macro.Input.moveCode
            let length = isMove ? 6 : 2
            guard at + length <= checksumIndex else { return nil }
            let long = at + length + 1 < checksumIndex && d[at + length + 1] == Self.longWaitMarker
                && remaining > (isMove ? 3 : 1)
            var wait = Int(isMove ? d[at] : d[at] & ~Self.releaseFlag) * unit
            if long { wait += Int(d[at + length]) * block }
            if isMove {
                let dx = Int(Int16(bitPattern: UInt16(d[at + 2]) << 8 | UInt16(d[at + 3])))
                let dy = Int(Int16(bitPattern: UInt16(d[at + 4]) << 8 | UInt16(d[at + 5])))
                part.steps.append(Macro.Step(input: .move(dx: dx, dy: dy), isPress: true, delay: wait))
            } else {
                guard let input = Macro.Input(code: d[at + 1]) else { return nil }
                part.steps.append(Macro.Step(input: input, isPress: d[at] & Self.releaseFlag == 0, delay: wait))
            }
            at += length + (long ? 2 : 0)
            remaining -= (isMove ? 3 : 1) + (long ? 1 : 0)
        }
        guard !part.steps.isEmpty else { return nil }
        switch d[Layout.playback] {
        case 1: part.playback = .untilAnyButton
        case 2: part.playback = .whileHeld
        default: part.playback = .times(max(Int(d[Layout.repeatCount]), 1))
        }
        return part
    }

    /// Puts the parts of one macro back together, first part first
    public func macro(from reports: [[UInt8]]) -> Macro? {
        let parts = reports.compactMap(part(from:))
        guard let first = parts.first, parts.count == reports.count else { return nil }
        return Macro(playback: first.playback, steps: parts.flatMap(\.steps))
    }

    /// A macro report is sent as pages of 60 bytes. Through the 2.4G receiver there are always
    /// three pages, and the last declares only the bytes the long report uses of it
    func pages(of report: [UInt8], throughReceiver: Bool) -> [[UInt8]] {
        let pageLength = 0x40
        let payloadLength = 60
        let lastPageDeclaredLength: UInt8 = 0x0c
        let pageCount = reportLength == 0x83 || throughReceiver ? 3 : 2
        let padding = [UInt8](repeating: 0, count: pageCount * payloadLength)
        let payload = Array((Array(report.dropFirst(Layout.firstSummed)) + padding).prefix(pageCount * payloadLength))
        return (0..<pageCount).map { page in
            let isShortened = throughReceiver && page == pageCount - 1
            let declaredLength = isShortened ? lastPageDeclaredLength : UInt8(pageLength)
            let header = [report[0], declaredLength, report[Layout.number], UInt8(page)]
            return header + payload[(page * payloadLength)..<((page + 1) * payloadLength)]
        }
    }

    /// Whether a report read back holds what `written` asked for
    func isStored(_ written: [UInt8], in readBack: [UInt8]) -> Bool {
        let settings = Layout.firstSummed..<checksumIndex
        return readBack.count == written.count && readBack[settings] == written[settings]
    }
}
