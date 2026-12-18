import XCTest
@testable import SharkKit

final class ReadSpecTests: XCTestCase {
    func testReadRequestNamesTheReportItsLengthAndTheProfile() {
        let spec = ReadSpec.dpi

        let request = spec.request()

        XCTAssertEqual(request, [0xa0, 0x04, 0x38, 0x00, 0x01, 0x00, 0x00, 0x00])
    }

    func testReadRequestCanNameAnotherProfile() {
        let spec = ReadSpec.buttons

        let request = spec.request(profile: 3)

        XCTAssertEqual(request, [0xa0, 0x08, 0x3b, 0x00, 0x03, 0x00, 0x00, 0x00])
    }

    func testReportsSharedByAllProfilesIgnoreTheProfileNumber() {
        let spec = ReadSpec.profiles

        let request = spec.request(profile: 3)

        XCTAssertEqual(request, [0xa0, 0x0c, 0x0a, 0x00, 0x00, 0x00, 0x00, 0x00])
    }

    func testReportLabeledWithAnotherProfileIsNotTheAnswer() {
        var report = Captured.buttons
        report[2] = 0x02

        let isAnswer = ReadSpec.buttons.isAnswer(report, forProfile: 1)

        XCTAssertFalse(isAnswer)
    }

    func testReportLabeledWithTheRequestedProfileIsTheAnswer() {
        let report = Captured.buttons

        let isAnswer = ReadSpec.buttons.isAnswer(report, forProfile: 1)

        XCTAssertTrue(isAnswer)
    }

    func testReportsSharedByAllProfilesAreNotCheckedForAProfile() {
        let report = Captured.profiles

        let isAnswer = ReadSpec.profiles.isAnswer(report, forProfile: 3)

        XCTAssertTrue(isAnswer)
    }

    func testVersionRequestUsesFlagZero() {
        let spec = ReadSpec.version

        let request = spec.request()

        XCTAssertEqual(request, [0xa0, 0x0b, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00])
    }

    func testNoSpecAsksForAForbiddenReport() {
        let specs = ReadSpec.all

        let ids = Set(specs.map(\.id))

        XCTAssertEqual(MouseUSB.forbiddenReports, [0x07, 0x10])
        XCTAssertTrue(ids.isDisjoint(with: MouseUSB.forbiddenReports))
    }

    func testAnswerCountingTwoBytesMoreIsAccepted() {
        let read: [UInt8] = [
            0x04, 0x3a, 0x01, 0x00, 0x00, 0x3f, 0x00, 0x01, 0x0f, 0x17, 0x1f, 0x3f, 0x6f, 0x07, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x02, 0x00, 0x00, 0x04, 0xff, 0x00, 0x00, 0x00, 0xff, 0x00, 0x00,
            0x00, 0xff, 0xff, 0xff, 0x00, 0x00, 0xff, 0xff, 0xff, 0x00, 0xff, 0xff, 0x40, 0x00, 0xff, 0xff,
            0xff, 0x01, 0x0e, 0x74, 0x00, 0x00, 0x00, 0x00,
        ]
        let variantX6 = KnownModel.variants[0]

        let isPlausible = ReadSpec.dpi.isPlausible(read, throughDongle: true)
        let isPlausibleByCable = ReadSpec.dpi.isPlausible(read)
        let settings = DPISettings(report: read, encoding: variantX6.dpiEncoding)

        XCTAssertTrue(isPlausible)
        XCTAssertFalse(isPlausibleByCable)
        XCTAssertEqual(settings?.stages.prefix(6).map(\.dpi), [800, 1200, 1600, 3200, 5600, 26000])
    }

    func testProfilesLeftInAVersionAnswerByCableAreRejected() {
        let stale: [UInt8] = [0x0b, 0x0a, 0x01, 0xfe, 0x05, 0xfa, 0x00, 0x00]

        let isPlausible = ReadSpec.version.isPlausible(stale)

        XCTAssertFalse(isPlausible)
    }

    func testDeviceReleaseReadsAsAFirmwareVersion() {
        let releases: [Int?] = [0x0110, 0x0107, 0, nil]

        let versions = releases.map { FirmwareVersion(deviceRelease: $0)?.text }

        XCTAssertEqual(versions, ["1.10", "1.07", nil, nil])
    }

    func testAnswerDeclaringAnotherLengthIsRejected() {
        var report = Sample.reports[.dpi]!
        report[1] += 1

        let isPlausible = ReadSpec.dpi.isPlausible(report)

        XCTAssertFalse(isPlausible)
    }

    func testCapturedReportsPassTheReadCheck() {
        for spec in ReadSpec.all {
            let report = Sample.reports[spec.key]!

            let plausible = spec.isPlausible(report)

            XCTAssertTrue(plausible, spec.key.rawValue)
            XCTAssertEqual(report.count, spec.length, spec.key.rawValue)
        }
    }

    func testReportWithADamagedByteFailsTheReadCheck() {
        for spec in [ReadSpec.lighting, .dpi, .buttons, .polling] {
            var report = Sample.reports[spec.key]!
            report[3] ^= 0x10

            let plausible = spec.isPlausible(report)

            XCTAssertFalse(plausible, spec.key.rawValue)
        }
    }

    func testLeftoverDataFromAnotherReportFailsTheReadCheck() {
        var leftover = [UInt8](repeating: 0, count: ReadSpec.lighting.length)
        leftover.replaceSubrange(0..<9, with: Captured.polling)

        let plausible = ReadSpec.lighting.isPlausible(leftover)

        XCTAssertFalse(plausible)
    }

    func testShortReportFailsTheReadCheck() {
        let report = Array(Captured.dpi.dropLast())

        let plausible = ReadSpec.dpi.isPlausible(report)

        XCTAssertFalse(plausible)
    }
}

final class ChecksumTests: XCTestCase {
    func testWrittenChecksumMatches() {
        var report: [UInt8] = [0x05, 0x0f, 0x01, 0xff, 0xff, 0xff, 0x00, 0x00]

        Checksum.write(into: &report, at: 6)

        XCTAssertEqual(Array(report[6...7]), [0x02, 0xfd])
        XCTAssertTrue(Checksum.matches(report, at: 6))
    }

    func testReportTooShortToHoldAChecksumDoesNotMatch() {
        let report: [UInt8] = [0x05, 0x0f, 0x01, 0x00]

        let matches = Checksum.matches(report, at: 11)

        XCTAssertFalse(matches)
    }
}

final class FirmwareVersionTests: XCTestCase {
    func testDecodesACapturedReport() throws {
        let report = Sample.reports[.version]!

        let version = try XCTUnwrap(FirmwareVersion(report: report))

        XCTAssertEqual(version.text, "1.07")
    }
}

final class HexTests: XCTestCase {
    func testHexTextRoundTrips() {
        let original: [UInt8] = [0x00, 0x0a, 0xff]

        let text = hexString(original)
        let parsed = bytes(fromHex: text)

        XCTAssertEqual(text, "00 0a ff")
        XCTAssertEqual(parsed, original)
    }
}
