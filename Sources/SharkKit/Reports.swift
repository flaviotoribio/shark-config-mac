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

    /// The reports that hold one profile's settings
    public static let settings = [polling, lighting, dpi, buttons]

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
    public func isPlausible(_ report: [UInt8], throughDongle: Bool = false) -> Bool {
        guard report.count == length, declaresLength(report, throughDongle: throughDongle) else { return false }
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

    /// Byte 1 of an answer is the report's length. Some dongles count two bytes more. By cable
    /// another length means the mouse returned what it held for an earlier request
    private func declaresLength(_ report: [UInt8], throughDongle: Bool) -> Bool {
        report[1] == UInt8(length) || throughDongle && length <= 0xfd && report[1] == UInt8(length + 2)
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
        precondition(!MouseUSB.forbiddenReports.contains(id), "Reports 0x07 and 0x10 must never be requested")
        let selector = isPerProfile ? UInt8(profile) : 0
        return [MouseUSB.handshakeReport, id, UInt8(length), 0x00, selector, 0x00, 0x00, 0x00]
    }
}

/// The combined report repeats one profile's polling, DPI, lighting and button settings. Some
/// models return only this report, so their settings are taken from it
enum CombinedReport {
    private static let polling = 3
    /// Where each report's settings start; its checksum follows them, low byte first
    private static let starts: [(spec: ReadSpec, at: Int, padding: Int)] = [(.dpi, 5, 1), (.lighting, 55, 0), (.buttons, 65, 0)]

    /// The settings reports held in `combined`, each rebuilt as the mouse would return it on its
    /// own. A part whose checksum does not match is left out
    static func parts(of combined: [UInt8]) -> RawReports {
        guard combined.count == ReadSpec.combined.length, combined[0] == ReadSpec.combined.id else { return [:] }
        var parts = RawReports()
        let profile = combined[2]
        let rate = [ReadSpec.polling.id, UInt8(ReadSpec.polling.length), profile, combined[polling], combined[polling + 1]]
        let pollingReport = rate + [UInt8](repeating: 0, count: ReadSpec.polling.length - rate.count)
        // An empty report would pass every checksum, so nothing is trusted without a valid rate
        guard ReadSpec.polling.isPlausible(pollingReport) else { return [:] }
        parts[.polling] = pollingReport
        for (spec, start, padding) in starts {
            guard let checksumIndex = spec.checksumIndex else { continue }
            let count = checksumIndex - Checksum.firstSummedIndex
            let checksum = start + count + padding
            var report = [spec.id, UInt8(spec.length), profile] + combined[start..<(start + count)]
            report += [combined[checksum + 1], combined[checksum]]
            report += [UInt8](repeating: 0, count: spec.length - report.count)
            if spec.isPlausible(report) { parts[spec.key] = report }
        }
        return parts
    }

    /// Where a combined report ends with the low byte of the buttons' checksum, puts the high
    /// byte after it. A low byte that does not match is left for `parts` to reject
    static func completingButtonChecksum(in combined: [UInt8]) -> [UInt8] {
        guard let (spec, start, padding) = starts.last, let checksumIndex = spec.checksumIndex else { return combined }
        let low = start + checksumIndex - Checksum.firstSummedIndex + padding
        guard combined.count > low + 1 else { return combined }
        let sum = combined[start..<low].reduce(0) { $0 &+ UInt16($1) }
        guard UInt8(sum & 0xff) == combined[low] else { return combined }
        var completed = combined
        completed[low + 1] = UInt8(sum >> 8)
        return completed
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

    /// The release number a mouse on its cable gives the computer, which is its firmware version
    public init?(deviceRelease: Int?) {
        guard let deviceRelease, (1...0xffff).contains(deviceRelease) else { return nil }
        major = UInt8(deviceRelease >> 8)
        minor = UInt8(deviceRelease & 0xff)
    }
}
