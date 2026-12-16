import Foundation

/// How one model stores a DPI stage in report 04. Every model uses the same layout (a low byte, a
/// high byte and up to two flag bits per stage); what the bytes mean differs
public struct DPIEncoding: Equatable, Sendable {
    enum Scheme: Equatable, Sendable {
        /// Sensor register values from a lookup table (R1, X11 and relatives).
        /// With `tripled`, positions above 340 are stored at a third of
        /// their value with the second flag set
        case table(tripled: Bool)
        /// The slider position minus one, as a 16-bit number
        case linear
        /// Linear, but above `threshold` the first flag is set and the
        /// number counts steps of 100 DPI
        case linearExtended(threshold: Int)
    }

    public struct Stored: Hashable, Sendable {
        public var low, high: UInt8
        /// Bit in report byte 6, and in byte 7 where the scheme uses it
        public var flagA, flagB: Bool
    }

    let scheme: Scheme
    /// The slider positions on offer, ascending
    let positions: [Int]
    /// Every DPI value the model accepts, ascending
    public let values: [Int]
    private let byStored: [Stored: Int]

    public static func table(_ maximum: Int, tripled: Bool = false) -> DPIEncoding {
        // From 302 up each pair of positions is stored as the same bytes, so only the first of
        // each pair is offered. In the tripled zone some positions share bytes too; one of each is
        // kept. Position 301 is not offered: its bytes do not hold the value its place suggests
        var positions = Array(1...min(maximum, unreliablePosition - 1))
        positions += stride(from: 302, through: min(maximum, 340), by: 2)
        if tripled { positions += [341, 342, 343, 345, 346, 348, 349, 350].filter { $0 <= maximum } }
        return DPIEncoding(.table(tripled: tripled), positions)
    }

    public static func linear(_ maximum: Int) -> DPIEncoding { DPIEncoding(.linear, Array(1...maximum)) }

    public static func linearExtended(_ maximum: Int, above threshold: Int) -> DPIEncoding {
        DPIEncoding(.linearExtended(threshold: threshold), Array(1...maximum))
    }

    private init(_ scheme: Scheme, _ positions: [Int]) {
        self.scheme = scheme
        self.positions = positions
        values = positions.map { DPIEncoding.dpi(scheme, position: $0) }
        var map: [Stored: Int] = [:]
        // Where two positions store the same bytes the lower one wins
        for position in positions.reversed() {
            map[DPIEncoding.store(scheme, position: position)] = DPIEncoding.dpi(scheme, position: position)
        }
        // A mouse holding the unreliable position's bytes shows the value below it
        if case .table = scheme, let last = positions.last, last > Self.unreliablePosition {
            let stored = DPIEncoding.store(scheme, position: Self.unreliablePosition)
            if map[stored] == nil { map[stored] = DPIEncoding.dpi(scheme, position: Self.unreliablePosition - 1) }
        }
        byStored = map
    }

    private static let unreliablePosition = 301

    public static func == (a: DPIEncoding, b: DPIEncoding) -> Bool { a.scheme == b.scheme && a.positions == b.positions }

    /// True when report byte 6 holds this scheme's flags
    var usesFlagA: Bool { scheme != .linear }
    /// What report byte 7 holds: a copy of byte 6, its own flags, always
    /// zero, or something that is not about DPI at all (a sensor option)
    enum FlagB { case copyOfA, own, zero, notDPI }
    var flagB: FlagB {
        switch scheme {
        case .table(let tripled): return tripled ? .own : .copyOfA
        case .linearExtended: return .zero
        case .linear: return .notDPI
        }
    }

    /// The value on offer closest to a slider position
    func dpi(atPosition position: Int) -> Int { nearest(DPIEncoding.dpi(scheme, position: position)) }

    public func nearest(_ dpi: Int) -> Int {
        values.min { abs($0 - dpi) < abs($1 - dpi) } ?? dpi
    }

    /// Index into `values` of the nearest supported DPI
    public func index(of dpi: Int) -> Int { values.firstIndex(of: nearest(dpi)) ?? 0 }

    public func decode(_ stored: Stored) -> Int? {
        var key = stored
        if flagB != .own { key.flagB = false }
        if !usesFlagA { key.flagA = false }
        return byStored[key]
    }

    /// Nil unless `dpi` is one of `values`
    public func encode(dpi: Int) -> Stored? {
        guard let i = values.firstIndex(of: dpi) else { return nil }
        return DPIEncoding.store(scheme, position: positions[i])
    }

    private static func dpi(_ scheme: Scheme, position v: Int) -> Int {
        switch scheme {
        case .table: return v <= 200 ? v * 50 : (v - 100) * 100
        case .linear: return v * 50
        case .linearExtended(let threshold): return v <= threshold ? v * 50 : (v - threshold / 2) * 100
        }
    }

    private static func store(_ scheme: Scheme, position v: Int) -> Stored {
        func number(_ n: Int, flag: Bool) -> Stored {
            Stored(low: UInt8(n & 0xff), high: UInt8(n >> 8), flagA: flag, flagB: false)
        }
        let table = registerTable
        switch scheme {
        case .linear:
            return number(v - 1, flag: false)
        case .linearExtended(let threshold):
            return v <= threshold ? number(v - 1, flag: false) : number(v - threshold / 2 - 1, flag: true)
        case .table:
            if v > 340 {
                let low = v == 350 ? 199 : table[(v - 100) * 100 / 150]
                return Stored(low: low, high: 0, flagA: false, flagB: true)
            }
            if v > 300 { return Stored(low: table[199 + (v - 300) / 2], high: 1, flagA: true, flagB: false) }
            if v >= 221 { return Stored(low: table[v - 101], high: 0, flagA: true, flagB: false) }
            if v >= 201 { return Stored(low: table[v - 1], high: 1, flagA: false, flagB: false) }
            return Stored(low: table[v - 1], high: 0, flagA: false, flagB: false)
        }
    }

    /// Entry i is the sensor register value for (i + 1) * 50 DPI, up to 10000 at index 199; the
    /// last 20 entries continue in steps of 100 up to 12000
    static let registerTable: [UInt8] = [
        1, 2, 3, 4, 5, 6, 8, 9, 10, 11, 12, 14, 15, 16, 17, 18, 19, 21, 22, 23,
        24, 25, 27, 28, 29, 30, 31, 32, 34, 35, 36, 37, 38, 39, 41, 42, 43, 44, 45, 47,
        48, 49, 50, 51, 52, 54, 55, 56, 57, 58, 59, 61, 62, 63, 64, 65, 67, 68, 69, 70,
        71, 72, 74, 75, 76, 77, 78, 79, 81, 82, 83, 84, 85, 87, 88, 89, 90, 91, 92, 94,
        95, 96, 97, 98, 99, 101, 102, 103, 104, 105, 107, 108, 109, 110, 111, 112, 114, 115, 116, 117,
        118, 119, 121, 122, 123, 124, 125, 127, 128, 129, 130, 131, 132, 134, 135, 136, 137, 138, 139, 141,
        142, 143, 144, 145, 147, 148, 149, 150, 151, 152, 154, 155, 156, 157, 158, 159, 161, 162, 163, 164,
        165, 167, 168, 169, 170, 171, 172, 174, 175, 176, 177, 178, 179, 181, 182, 183, 184, 185, 187, 188,
        189, 190, 191, 192, 194, 195, 196, 197, 198, 199, 201, 202, 203, 204, 205, 207, 208, 209, 210, 211,
        212, 214, 215, 216, 217, 218, 219, 221, 222, 223, 224, 225, 227, 228, 229, 230, 231, 232, 234, 235,
        118, 119, 121, 122, 123, 124, 125, 127, 128, 129, 130, 131, 132, 134, 135, 136, 137, 138, 139, 141,
    ]
}
