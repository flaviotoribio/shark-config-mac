import XCTest
@testable import SharkKit

final class DPISettingsTests: XCTestCase {
    func testDecodesTheStagesOfACapturedReport() throws {
        let report = Captured.dpi

        let settings = try XCTUnwrap(DPISettings(report: report, encoding: Captured.encoding))

        XCTAssertEqual(settings.stages.prefix(6).map(\.dpi), [800, 1600, 2400, 3200, 5000, 18000])
        XCTAssertEqual(settings.enabledCount, 6)
        XCTAssertEqual(settings.activeStage, 3)
        XCTAssertEqual(settings.activeDPI, 3200)
        XCTAssertEqual(settings.stages[0].color, RGB(r: 0xff, g: 0, b: 0))
        XCTAssertTrue(settings.checksumOK)
    }

    func testStageWithUnknownBytesHasNoDPI() throws {
        let report = Captured.dpi  // stages 7 and 8 were never set: zeros

        let settings = try XCTUnwrap(DPISettings(report: report, encoding: Captured.encoding))

        XCTAssertNil(settings.stages[7].dpi)
        XCTAssertFalse(settings.stages[7].isEnabled)
    }

    func testDetectsACorruptedChecksum() throws {
        var report = Captured.dpi
        report[8] ^= 0x01

        let settings = try XCTUnwrap(DPISettings(report: report, encoding: Captured.encoding))

        XCTAssertFalse(settings.checksumOK)
    }

    func testTruncatedReportIsRefused() {
        let report = Array(Captured.dpi.prefix(40))

        let settings = DPISettings(report: report, encoding: Captured.encoding)

        XCTAssertNil(settings)
    }
}

final class DPIEncodingTests: XCTestCase {
    func testEveryOfferedValueSurvivesEncodingAndDecoding() throws {
        for model in KnownModel.all {
            let encoding = model.dpiEncoding

            for dpi in encoding.values {
                let stored = try XCTUnwrap(encoding.encode(dpi: dpi))
                let decoded = encoding.decode(stored)

                XCTAssertEqual(decoded, dpi, "slot \(model.slot)")
            }
        }
    }

    func testValuesAreAscendingWithoutDuplicates() {
        for model in KnownModel.all {
            let values = model.dpiEncoding.values

            let sorted = Array(Set(values)).sorted()

            XCTAssertEqual(values, sorted, "slot \(model.slot)")
            XCTAssertEqual(values.first, DPISettings.minimumDPI, "slot \(model.slot)")
        }
    }

    func testNearestRoundsToAValueTheModelOffers() {
        let encoding = Captured.encoding  // steps of 100 above 10000

        let rounded = encoding.nearest(12_340)
        let clamped = encoding.nearest(99_999)

        XCTAssertEqual(rounded, 12_300)
        XCTAssertEqual(clamped, 18_000)
    }

    func testEncodingAValueTheModelDoesNotOfferFails() {
        let encoding = Captured.encoding

        let stored = encoding.encode(dpi: 10_050)

        XCTAssertNil(stored)
    }
}

final class DPIDraftTests: XCTestCase {
    private func capturedDraft() throws -> DPIDraft {
        DPIDraft(try XCTUnwrap(DPISettings(report: Captured.dpi, encoding: Captured.encoding)), encoding: Captured.encoding)
    }

    func testUnchangedDraftReproducesTheReportByteForByte() throws {
        let draft = try capturedDraft()

        let report = draft.writeReport(basedOn: Captured.dpi, encoding: Captured.encoding)

        XCTAssertEqual(report, Captured.dpi)
    }

    func testChangingOneStageChangesOnlyItsBytesAndTheChecksum() throws {
        var draft = try capturedDraft()
        draft.stages[0].dpi = 400

        let report = try XCTUnwrap(draft.writeReport(basedOn: Captured.dpi, encoding: Captured.encoding))

        let changed = report.indices.filter { report[$0] != Captured.dpi[$0] }
        XCTAssertEqual(changed, [8, 51])  // stage 1's low byte and the checksum's low byte
        XCTAssertEqual(DPISettings(report: report, encoding: Captured.encoding)?.stages[0].dpi, 400)
        XCTAssertTrue(ReadSpec.dpi.isPlausible(report))
    }

    func testStageCountAndActiveStageAreWritten() throws {
        var draft = try capturedDraft()
        draft.stageCount = 3
        draft.activeStage = 1

        let report = try XCTUnwrap(draft.writeReport(basedOn: Captured.dpi, encoding: Captured.encoding))

        XCTAssertEqual(report[5], 0b0000_0111)
        XCTAssertEqual(report[24], 2)
    }

    func testStageColorIsWritten() throws {
        var draft = try capturedDraft()
        draft.stages[2].color = RGB(r: 0x12, g: 0x34, b: 0x56)

        let report = try XCTUnwrap(draft.writeReport(basedOn: Captured.dpi, encoding: Captured.encoding))

        XCTAssertEqual(Array(report[31...33]), [0x12, 0x34, 0x56])
    }

    func testStagesThatWereNeverSetKeepTheirBytes() throws {
        var draft = try capturedDraft()
        draft.stages[7].dpi = 9000  // stage 8 is off and holds zeros

        let report = try XCTUnwrap(draft.writeReport(basedOn: Captured.dpi, encoding: Captured.encoding))

        XCTAssertEqual(report[15], 0)
        XCTAssertEqual(report[23], 0)
    }

    func testSensorOptionBytesAreLeftAlone() throws {
        let model = model(slot: 8)
        let original = blankDPIReport { $0[3] = 1; $0[4] = 1; $0[6] = 1; $0[7] = 1 }
        var draft = DPIDraft(
            try XCTUnwrap(DPISettings(report: original, encoding: model.dpiEncoding)),
            encoding: model.dpiEncoding
        )
        draft.stages[0].dpi = 1600

        let report = try XCTUnwrap(draft.writeReport(basedOn: original, encoding: model.dpiEncoding))

        XCTAssertEqual([report[3], report[4], report[6], report[7]], [1, 1, 1, 1])
    }

    func testDraftWithAnActiveStageBeyondTheCountIsRefused() throws {
        var draft = try capturedDraft()
        draft.stageCount = 2
        draft.activeStage = 4

        let report = draft.writeReport(basedOn: Captured.dpi, encoding: Captured.encoding)

        XCTAssertNil(report)
    }

    func testDraftWithAnUnsupportedDPIIsRefused() throws {
        var draft = try capturedDraft()
        draft.stages[0].dpi = 18_050

        let report = draft.writeReport(basedOn: Captured.dpi, encoding: Captured.encoding)

        XCTAssertNil(report)
    }

    func testDraftBasedOnAnotherReportIsRefused() throws {
        let draft = try capturedDraft()

        let report = draft.writeReport(basedOn: Captured.lighting, encoding: Captured.encoding)

        XCTAssertNil(report)
    }
}
