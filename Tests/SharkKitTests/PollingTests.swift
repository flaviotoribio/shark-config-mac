import XCTest
@testable import SharkKit

final class PollingTests: XCTestCase {
    func testDecodesACapturedReport() throws {
        let report = Captured.polling

        let polling = try XCTUnwrap(Polling(report: report))

        XCTAssertEqual(polling.hertz, 1000)
        XCTAssertTrue(polling.isValid)
        XCTAssertNil(polling.receiverHertz)
    }

    func testFlagsAReportWhoseComplementByteIsWrong() throws {
        var report = Captured.polling
        report[4] = 0x00

        let polling = try XCTUnwrap(Polling(report: report))

        XCTAssertFalse(polling.isValid)
    }

    func testStandardCodes() {
        let expected: [Int: UInt8] = [125: 0x08, 250: 0x04, 500: 0x02, 1000: 0x01]

        for (hertz, code) in expected {
            let report = Polling(code: 0x01, scheme: .standard).writeReport(hertz: hertz)

            XCTAssertEqual(report, [0x06, 0x09, 0x01, code, ~code, 0, 0, 0, 0], "\(hertz) Hz")
        }
    }

    func testExtendedCodes() {
        let expected: [Int: UInt8] = [125: 0x20, 250: 0x10, 500: 0x08, 1000: 0x04, 2000: 0x02, 4000: 0x01, 8000: 0x40]

        for (hertz, code) in expected {
            let report = Polling(code: 0x04, scheme: .extended).writeReport(hertz: hertz)
            let decoded = Polling(code: code, scheme: .extended).hertz

            XCTAssertEqual(report?[3], code, "\(hertz) Hz")
            XCTAssertEqual(report?[4], ~code, "\(hertz) Hz")
            XCTAssertEqual(decoded, hertz)
        }
    }

    func testDualCodeHoldsBothRates() {
        let polling = Polling(code: 0x63, scheme: .dual)

        let hertz = polling.hertz
        let receiverHertz = polling.receiverHertz

        XCTAssertEqual(hertz, 500)
        XCTAssertEqual(receiverHertz, 4000)
    }

    func testChangingOneDualRateKeepsTheOther() {
        let polling = Polling(code: 0x63, scheme: .dual)

        let mainChanged = polling.writeReport(hertz: 1000)
        let receiverChanged = polling.writeReport(receiverHertz: 8000)

        XCTAssertEqual(mainChanged?[3], 0x64)
        XCTAssertEqual(receiverChanged?[3], 0x73)
        XCTAssertEqual(receiverChanged?[4], ~UInt8(0x73))
    }

    func testUnreadableDualHalfIsSentAs1000Hertz() {
        let polling = Polling(code: 0x02, scheme: .dual)

        let report = polling.writeReport(hertz: 125)

        XCTAssertEqual(report?[3], 0x41)
    }

    func testRateTheModelDoesNotOfferIsRefused() {
        let standard = Polling(code: 0x01, scheme: .standard)
        let dual = Polling(code: 0x44, scheme: .dual)

        let tooFast = standard.writeReport(hertz: 2000)
        let noReceiverSetting = standard.writeReport(receiverHertz: 1000)
        let tooFastWithoutReceiver = dual.writeReport(hertz: 8000)

        XCTAssertNil(tooFast)
        XCTAssertNil(noReceiverSetting)
        XCTAssertNil(tooFastWithoutReceiver)
    }

    func testCodeTheModelDoesNotUseHasNoRate() {
        let polling = Polling(code: 0x40, scheme: .standard)

        let hertz = polling.hertz

        XCTAssertNil(hertz)
    }

    func testEveryWrittenReportPassesTheReadCheck() throws {
        for scheme in [PollingScheme.standard, .extended, .dual] {
            for hertz in scheme.rates {
                let polling = Polling(code: 0x01, scheme: scheme)

                let report = try XCTUnwrap(polling.writeReport(hertz: hertz))

                XCTAssertTrue(ReadSpec.polling.isPlausible(report))
                XCTAssertEqual(Polling(report: report, scheme: scheme)?.hertz, hertz)
            }
        }
    }
}
