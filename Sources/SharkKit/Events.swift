import Foundation

public struct Battery: Equatable, Sendable {
    /// 0 to 100. Some models report in steps of 10, others in steps of 1
    public let percent: Int
    public let isCharging: Bool
    public let isFull: Bool
    public let status: UInt8

    init(percent: Int, isCharging: Bool, isFull: Bool, status: UInt8) {
        self.percent = percent
        self.isCharging = isCharging
        self.isFull = isFull
        self.status = status
    }

    /// A level from the Bluetooth battery service, which says nothing about charging
    public init?(serviceLevel: Int?) {
        guard let serviceLevel, (0...100).contains(serviceLevel) else { return nil }
        self.init(percent: serviceLevel, isCharging: false, isFull: false, status: 0)
    }

    /// By cable a mouse that is not full is charging, whatever state it reports
    public func connected(byCable isWired: Bool) -> Battery {
        guard isWired, !isFull, !isCharging else { return self }
        return Battery(percent: percent, isCharging: true, isFull: false, status: status)
    }
}

public enum MouseEvent: Equatable, Sendable {
    case battery(Battery)
    case dpiStage(Int)
    case polling(code: UInt8)
    /// The value as sent; `KnownModel.lightMode(fromEvent:)` turns it into a mode
    case lightMode(value: UInt8)
    /// The mouse's verdict on a settings report it was sent
    case commandResult(report: UInt8, accepted: Bool)
    /// The active profile changed (zero-based)
    case profile(Int)
    case unknown(code: UInt8)

    public static func modelID(data d: [UInt8]) -> UInt8? { d.count >= 4 ? d[0] : nil }

    /// Decodes the data of input report 03, report ID not included:
    /// `<model> <code> <low> <high>`. The battery event arrives about every 2 seconds
    public init?(data d: [UInt8]) {
        guard d.count >= 4 else { return nil }
        let code = d[1]
        let low = d[2]
        let high = d[3]
        switch code {
        case 0x40, 0x41:
            // low = state (3 charging, 2 full), high = level. Some models send 0x41
            // A level of zero is a mouse that has not measured its battery yet
            guard high != 0 else {
                self = .unknown(code: code)
                return
            }
            let isFull = low == 2
            let percent = isFull ? 100 : KnownModel.with(id: d[0])?.batteryPercent(level: high) ?? min(Int(high), 100)
            self = .battery(Battery(percent: percent, isCharging: low == 3, isFull: isFull, status: low))
        case 0x10: self = .dpiStage(Int(low) - 1)
        case 0x20: self = .polling(code: low)
        case 0x70: self = .lightMode(value: low)
        case 0x50: self = .commandResult(report: high, accepted: low == 0)
        case 0x80: self = .profile(Int(low))
        default: self = .unknown(code: code)
        }
    }
}
