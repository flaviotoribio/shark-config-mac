import Foundation

public enum ReportKey: String, CaseIterable, Sendable {
    case version, polling, lighting, dpi, buttons, combined, profiles, macro
}

public typealias RawReports = [ReportKey: [UInt8]]

public struct ReadSpec: Sendable {
    public let key: ReportKey
    public let id: UInt8
    /// Total length, including the report ID byte
    public let length: Int
    /// 1 for the reports each on-board profile has its own copy of
    public let flag: UInt8
    /// Where the report's checksum sits, for the reports that have one
    let checksumIndex: Int?

    public static let version = ReadSpec(key: .version, id: 0x0b, length: 8, flag: 0, checksumIndex: nil)
    public static let polling = ReadSpec(key: .polling, id: 0x06, length: 9, flag: 1, checksumIndex: nil)
    public static let lighting = ReadSpec(key: .lighting, id: 0x05, length: 15, flag: 1, checksumIndex: 11)
    public static let dpi = ReadSpec(key: .dpi, id: 0x04, length: 56, flag: 1, checksumIndex: 50)
    public static let buttons = ReadSpec(key: .buttons, id: 0x08, length: 59, flag: 1, checksumIndex: 57)
    public static let combined = ReadSpec(key: .combined, id: 0x0a, length: 0x80, flag: 1, checksumIndex: nil)

    public static let profiles = ReadSpec(key: .profiles, id: 0x0c, length: 10, flag: 0, checksumIndex: nil)

    /// One per button; the read request names the macro where other reports name the profile
    public static let macro = ReadSpec(key: .macro, id: 0x09, length: 0x83, flag: 1, checksumIndex: nil)

    public static let all = [version, polling, lighting, dpi, buttons, combined, profiles]

    public static func spec(for key: ReportKey) -> ReadSpec {
        switch key {
        case .version: version
        case .polling: polling
        case .lighting: lighting
        case .dpi: dpi
        case .buttons: buttons
        case .combined: combined
        case .profiles: profiles
        case .macro: macro
        }
    }

    /// Through the dongle a read sometimes returns leftover data, so every read is checked against
    /// the report's length and its checksum or complement byte
    public func isPlausible(_ report: [UInt8]) -> Bool {
        guard report.count == length, report[1] == UInt8(length) else { return false }
        if let checksumIndex { return Checksum.matches(report, at: checksumIndex) }
        if key == .polling { return report[3] != 0 && report[3] ^ report[4] == 0xff }
        if key == .profiles { return ProfileSettings(report: report) != nil }
        return true
    }

    /// Everything after the three-byte header, up to and including the checksum. A write is
    /// confirmed by comparing these bytes with what the mouse reads back
    var settingsRange: Range<Int> {
        if let checksumIndex { return 3..<(checksumIndex + 2) }
        return key == .polling ? 3..<5 : 3..<length
    }

    /// The header every written report starts with: ID, length, 01
    func stampHeader(on report: inout [UInt8]) {
        report[0] = id
        report[1] = UInt8(length)
        report[2] = 0x01
    }

    var isPerProfile: Bool { flag != 0 }

    /// A read now and then returns a report labeled with another profile; such an answer is
    /// not trusted, since it may hold that profile's settings
    func isAnswer(_ report: [UInt8], forProfile profile: Int) -> Bool {
        !isPerProfile || report[2] == UInt8(profile)
    }

    /// The "allow one read" request. Its fifth byte names the profile to read
    public func request(profile: Int = 1) -> [UInt8] {
        precondition(id != MouseUSB.bootloaderReport, "Report 0x10 must never be requested.")
        let selector = isPerProfile ? UInt8(profile) : 0
        return [MouseUSB.handshakeReport, id, UInt8(length), 0x00, selector, 0x00, 0x00, 0x00]
    }
}

public struct FirmwareVersion: Equatable, Sendable {
    public let major, minor: UInt8
    public var text: String { String(format: "%d.%02x", major, minor) }

    public init?(report d: [UInt8]) {
        guard d.count >= 4 else { return nil }
        major = d[2]
        minor = d[3]
    }
}
