import XCTest
@testable import SharkKit

final class ProfileSettingsTests: XCTestCase {
    func testDecodesACapturedReport() {
        let report = Captured.profiles

        let profiles = ProfileSettings(report: report)

        XCTAssertEqual(profiles, ProfileSettings(current: 1, count: 5))
    }

    func testDecodesAReportShiftedByOneByte() {
        let report: [UInt8] = [0x0c, 0x0a, 0x02, 0x01, 0xfe, 0x05, 0xfa, 0x00, 0x00, 0x00]

        let profiles = ProfileSettings(report: report)

        XCTAssertEqual(profiles, ProfileSettings(current: 1, count: 5))
    }

    func testReportWithABrokenComplementIsRefused() {
        var report = Captured.profiles
        report[3] = 0x00

        let profiles = ProfileSettings(report: report)

        XCTAssertNil(profiles)
    }

    func testWriteReportPairsEachValueWithItsComplement() {
        let profiles = ProfileSettings(current: 2, count: 5)

        let report = profiles.writeReport

        XCTAssertEqual(report, [0x0c, 0x0a, 0x02, 0xfd, 0x05, 0xfa, 0x00, 0x00, 0x00, 0x00])
    }

    func testWriteReportReadsBackAsTheSameSettings() throws {
        let profiles = ProfileSettings(current: 3, count: 4)

        let report = try XCTUnwrap(profiles.writeReport)

        XCTAssertEqual(ProfileSettings(report: report), profiles)
    }

    func testProfileBeyondTheCountIsRefused() {
        let profiles = ProfileSettings(current: 4, count: 3)

        let report = profiles.writeReport

        XCTAssertNil(report)
    }

    func testMoreThanFiveProfilesAreRefused() {
        let profiles = ProfileSettings(current: 1, count: 6)

        let report = profiles.writeReport

        XCTAssertNil(report)
    }
}
