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

    func testEarlierModelsAnnounceARateChangeAsTheReportCode() {
        let r1 = model(slot: 3)

        let rates = [0x08, 0x04, 0x02, 0x01].map { r1.polling(fromEvent: $0).hertz }

        XCTAssertEqual(rates, [125, 250, 500, 1000])
    }

    func testLaterModelsAnnounceARateChangeAsPositions() {
        let g3 = model(slot: 14)

        let rates = [0x11, 0x12, 0x13, 0x74, 0x05].map { g3.polling(fromEvent: $0).hertz }

        XCTAssertEqual(rates, [125, 250, 500, 1000, nil])
    }

    func testDualRateEventHoldsBothPositions() {
        let x8Pro = model(slot: 13)

        let polling = x8Pro.polling(fromEvent: 0x74)

        XCTAssertEqual(polling.hertz, 1000)
        XCTAssertEqual(polling.receiverHertz, 8000)
    }

    func testFastestRatesAreOnlyOfferedByCable() {
        let x3Pro = model(slot: 8)
        let r1 = model(slot: 3)

        let offered = [x3Pro.pollingRates(isWired: true), x3Pro.pollingRates(isWired: false), r1.pollingRates(isWired: false)]

        XCTAssertEqual(offered[0], [125, 250, 500, 1000, 2000, 4000, 8000])
        XCTAssertEqual(offered[1], [125, 250, 500, 1000])
        XCTAssertEqual(offered[2], [125, 250, 500, 1000])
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
