import Foundation

/// How a model packs its polling rate into report 06
public enum PollingScheme: Equatable, Sendable {
    /// One bit per rate, 125 to 1000 Hz. Used by most models
    case standard
    /// One bit per rate, 125 to 8000 Hz, with its own bit order
    case extended
    /// Two rates in one byte: the low half is the rate over the cable and the
    /// standard dongle, the high half the rate with the high-speed receiver.
    /// Each half is the rate's position in its list, counted from 1
    case dual

    static let standardRates = [125, 250, 500, 1000]
    static let highSpeedRates = [125, 250, 500, 1000, 2000, 4000, 8000]
    private static let standardCodes: [UInt8] = [0x08, 0x04, 0x02, 0x01]
    private static let extendedCodes: [UInt8] = [0x20, 0x10, 0x08, 0x04, 0x02, 0x01, 0x40]
    /// Sent for a half that could not be read: 1000 Hz
    private static let fallbackIndex = 3

    /// The rates on offer for the main setting, slowest first
    public var rates: [Int] { self == .extended ? Self.highSpeedRates : Self.standardRates }

    /// The rates on offer for the high-speed receiver; empty unless the model has that second setting
    public var receiverRates: [Int] { self == .dual ? Self.highSpeedRates : [] }

    func hertz(code: UInt8) -> Int? {
        switch self {
        case .standard: return Self.standardCodes.firstIndex(of: code).map { Self.standardRates[$0] }
        case .extended: return Self.extendedCodes.firstIndex(of: code).map { Self.highSpeedRates[$0] }
        case .dual: return Self.rate(in: Self.standardRates, position: code & 0x0f)
        }
    }

    /// The report code for the value a rate-change event carries. With positions the low half
    /// counts into the main rates and the high half into the receiver's, both from 1
    func code(fromEvent value: UInt8, holdsPositions: Bool) -> UInt8 {
        guard holdsPositions, self != .dual else { return value }
        let codes = self == .standard ? Self.standardCodes : Self.extendedCodes
        let index = Int(value & 0x0f) - 1
        return codes.indices.contains(index) ? codes[index] : 0
    }

    func receiverHertz(code: UInt8) -> Int? {
        self == .dual ? Self.rate(in: Self.highSpeedRates, position: code >> 4) : nil
    }

    /// The code byte for the given rates. A rate left nil keeps what `current` holds
    func code(hertz: Int?, receiverHertz: Int?, current: UInt8) -> UInt8? {
        switch self {
        case .standard, .extended:
            guard receiverHertz == nil else { return nil }
            guard let hertz else { return current }
            guard let index = rates.firstIndex(of: hertz) else { return nil }
            return self == .standard ? Self.standardCodes[index] : Self.extendedCodes[index]
        case .dual:
            guard let low = Self.position(of: hertz, in: Self.standardRates, current: current & 0x0f),
                  let high = Self.position(of: receiverHertz, in: Self.highSpeedRates, current: current >> 4)
            else { return nil }
            return high << 4 | low
        }
    }

    private static func rate(in rates: [Int], position: UInt8) -> Int? {
        rates.indices.contains(Int(position) - 1) ? rates[Int(position) - 1] : nil
    }

    /// One-based position of `hertz` in `rates`; with no new rate, the current position if it is
    /// valid, otherwise the fallback
    private static func position(of hertz: Int?, in rates: [Int], current: UInt8) -> UInt8? {
        if let hertz { return rates.firstIndex(of: hertz).map { UInt8($0 + 1) } }
        return rates.indices.contains(Int(current) - 1) ? current : UInt8(fallbackIndex + 1)
    }
}

/// The polling rate as stored in report 06: `06 09 01 <code> <complement of code>`
public struct Polling: Equatable, Sendable {
    public let code: UInt8
    /// False when byte 4 is not the bitwise complement of the code
    public let isValid: Bool
    public let scheme: PollingScheme

    /// The rate in use over the cable and the standard dongle; nil if the code is not one this model uses
    public var hertz: Int? { scheme.hertz(code: code) }
    /// The rate set for the high-speed receiver, on models that store one
    public var receiverHertz: Int? { scheme.receiverHertz(code: code) }

    public init(code: UInt8, scheme: PollingScheme = .standard, isValid: Bool = true) {
        self.code = code
        self.scheme = scheme
        self.isValid = isValid
    }

    public init?(report d: [UInt8], scheme: PollingScheme = .standard) {
        guard d.count >= 5 else { return nil }
        self.init(code: d[3], scheme: scheme, isValid: d[3] ^ d[4] == 0xff)
    }

    /// Nil if a rate is not one this model offers
    public func writeReport(hertz: Int? = nil, receiverHertz: Int? = nil) -> [UInt8]? {
        guard let code = scheme.code(hertz: hertz, receiverHertz: receiverHertz, current: code) else { return nil }
        return [0x06, 0x09, 0x01, code, ~code, 0x00, 0x00, 0x00, 0x00]
    }
}
