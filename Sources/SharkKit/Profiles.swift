import Foundation

/// The on-board profiles: which one is active and how many the mouse cycles through
public struct ProfileSettings: Equatable, Sendable {
    public static let maximumCount = 5

    /// 1-based
    public var current: Int
    public var count: Int

    public init(current: Int, count: Int) {
        self.current = current
        self.count = count
    }

    /// Each value is followed by its complement. The mouse sometimes puts an
    /// extra byte before the first pair, so both positions are tried
    public init?(report d: [UInt8]) {
        guard d.count >= ReadSpec.profiles.length, d[0] == ReadSpec.profiles.id else { return nil }
        func isPair(at index: Int) -> Bool { d[index] ^ d[index + 1] == 0xff }
        let candidates: [Int] = [2, 3]
        guard let start = candidates.first(where: { isPair(at: $0) && isPair(at: $0 + 2) }) else { return nil }
        self.init(current: Int(d[start]), count: Int(d[start + 2]))
        guard isValid else { return nil }
    }

    public var isValid: Bool {
        (1...Self.maximumCount).contains(count) && (1...count).contains(current)
    }

    public var writeReport: [UInt8]? {
        guard isValid else { return nil }
        let current = UInt8(current)
        let count = UInt8(count)
        return [ReadSpec.profiles.id, UInt8(ReadSpec.profiles.length), current, ~current, count, ~count, 0, 0, 0, 0]
    }
}
