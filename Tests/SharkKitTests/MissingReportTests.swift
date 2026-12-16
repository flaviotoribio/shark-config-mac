import XCTest
@testable import SharkKit

/// What the library does for a mouse that leaves reports unanswered
final class CombinedReportTests: XCTestCase {
    private let combined = Sample.reports[.combined]!

    func testHoldsTheSettingsReportsOfARealMouse() {
        let report = combined

        let parts = CombinedReport.parts(of: report)

        XCTAssertEqual(parts[.polling], Captured.polling)
        XCTAssertEqual(parts[.dpi], Captured.dpi)
        XCTAssertEqual(parts[.lighting], Captured.lighting)
        XCTAssertEqual(parts[.buttons], Captured.buttons)
        XCTAssertEqual(parts.count, 4)
    }

    func testPartsCarryTheProfileOfTheCombinedReport() {
        var report = combined
        report[2] = 0x04

        let parts = CombinedReport.parts(of: report)

        XCTAssertEqual(Set(parts.values.map { $0[2] }), [0x04])
    }

    func testPartWithAWrongChecksumIsLeftOut() {
        var report = combined
        report[70] ^= 0xff

        let parts = CombinedReport.parts(of: report)

        XCTAssertNil(parts[.buttons])
        XCTAssertEqual(parts[.dpi], Captured.dpi)
        XCTAssertEqual(parts[.lighting], Captured.lighting)
    }

    func testEmptyOrShortReportHoldsNothing() {
        let empty = [UInt8](repeating: 0, count: ReadSpec.combined.length)
        let short = Array(combined.prefix(60))

        let parts = [empty, short, []].map(CombinedReport.parts(of:))

        XCTAssertEqual(parts.map(\.count), [0, 0, 0])
    }
}

final class AssumedReportTests: XCTestCase {
    private var everyModel: [KnownModel] { KnownModel.all + KnownModel.olderUnits }

    func testEveryModelHasAValidDefaultForEachSettingsReport() throws {
        for model in everyModel {
            let reports = try ReadSpec.settings.map { spec in
                try XCTUnwrap(FactoryDefaults.report(spec.key, for: model), "\(model.name) \(spec.key)")
            }

            for (spec, report) in zip(ReadSpec.settings, reports) {
                XCTAssertTrue(spec.isPlausible(report), "\(model.name) \(spec.key)")
            }
        }
    }

    func testDefaultDPIReportHoldsTheFactoryStagesAndNothingInTheUnusedOnes() throws {
        for model in everyModel {
            let report = try XCTUnwrap(FactoryDefaults.report(.dpi, for: model))

            let dpi = try XCTUnwrap(DPISettings(report: report, encoding: model.dpiEncoding))

            XCTAssertEqual(dpi.stages.prefix(6).map(\.dpi), FactoryDefaults.stages(for: model), model.name)
            XCTAssertEqual(dpi.enabledCount, 6, model.name)
            XCTAssertEqual(dpi.activeStage, 1, model.name)
            XCTAssertEqual(report[14...15] + report[22...23], [0, 0, 0, 0], model.name)
            XCTAssertEqual(report[6] & 0xc0, 0, model.name)
            XCTAssertEqual(SensorOptions(report: report, layout: model.sensorLayout), FactoryDefaults.sensor(for: model), model.name)
        }
    }

    func testDefaultDPIReportOfTheR1IsWhatARealOneHolds() throws {
        let model = Captured.model
        var untouched = Captured.dpi
        untouched[24] = 0x02
        Checksum.write(into: &untouched, at: 50)

        let report = try XCTUnwrap(FactoryDefaults.report(.dpi, for: model))

        XCTAssertEqual(report, untouched)
    }

    func testDefaultLightingReportHoldsTheFactoryTimers() throws {
        for model in everyModel {
            let report = try XCTUnwrap(FactoryDefaults.report(.lighting, for: model))

            let lighting = try XCTUnwrap(Lighting(report: report, sleepStepSeconds: model.sleepStepSeconds))

            XCTAssertEqual(lighting.sleepSeconds, model.sleepStepSeconds, model.name)
            XCTAssertEqual(lighting.deepSleepMinutes, 10, model.name)
            XCTAssertEqual(lighting.debounceMilliseconds, 8, model.name)
            XCTAssertEqual(lighting.brightness, 8, model.name)
        }
    }

    func testDefaultPollingRateIsOneTheConnectionCarries() throws {
        let fast = model(slot: 8)

        let rates = try [true, false].map { isWired in
            try XCTUnwrap(FactoryDefaults.report(.polling, for: fast, isWired: isWired))
        }.map { Polling(report: $0, scheme: fast.polling)?.hertz }

        XCTAssertEqual(rates, [8000, 1000])
        for model in everyModel where model.slot != 8 {
            let report = try XCTUnwrap(FactoryDefaults.report(.polling, for: model))
            XCTAssertEqual(Polling(report: report, scheme: model.polling)?.hertz, 1000, model.name)
        }
    }

    func testReportsThatAreNotSettingsHaveNoDefault() {
        let keys: [ReportKey] = [.version, .combined, .profiles, .macro]

        let reports = keys.map { FactoryDefaults.report($0, for: Captured.model) }

        XCTAssertEqual(reports, [nil, nil, nil, nil])
    }

    func testOnlyTheMissingReportsAreFilledIn() {
        var read = Sample.reports
        read[.dpi] = nil
        read[.combined] = nil

        let (completed, assumed) = FactoryDefaults.completing(read, for: Captured.model)

        XCTAssertEqual(assumed, [.dpi])
        XCTAssertEqual(completed[.lighting], Captured.lighting)
        XCTAssertEqual(completed[.dpi], FactoryDefaults.report(.dpi, for: Captured.model))
        XCTAssertNil(completed[.combined])
    }

    func testSilentMouseGetsEverySettingsReportAsDefaults() {
        let read = RawReports()

        let (completed, assumed) = FactoryDefaults.completing(read, for: model(slot: 2))

        XCTAssertEqual(assumed, [.polling, .lighting, .dpi, .buttons])
        XCTAssertEqual(Set(completed.keys), assumed)
    }

    func testResetOfASilentMouseSendsTheDefaults() throws {
        let silent = model(slot: 5)

        let reports = try XCTUnwrap(FactoryDefaults.reports(for: silent, current: [:]))

        XCTAssertEqual(reports.map(\.key), [.polling, .lighting, .dpi, .buttons])
        for (key, report) in reports {
            XCTAssertEqual(report, FactoryDefaults.report(key, for: silent), "\(key)")
        }
    }

    func testResetClearsStagesThatAreOff() throws {
        var current = Sample.reports
        let draft = DPIDraft(
            stages: Array(repeating: .init(dpi: 18000, color: RGB(r: 1, g: 2, b: 3)), count: 8),
            stageCount: 8,
            activeStage: 0
        )
        current[.dpi] = try XCTUnwrap(draft.writeReport(basedOn: Captured.dpi, encoding: Captured.encoding))

        let reports = try XCTUnwrap(FactoryDefaults.reports(for: Captured.model, current: current))

        let report = try XCTUnwrap(reports.first { $0.key == .dpi }?.report)
        XCTAssertEqual(report[14...15] + report[22...23], [0, 0, 0, 0])
        XCTAssertEqual(report[5], 0x3f)
        XCTAssertEqual(report[6] & 0xc0, 0)
    }

    func testResetPutsLiftOffBackToOneMillimeter() throws {
        let models = everyModel.filter { !$0.liftOffDistances.isEmpty }

        let distances = models.map { FactoryDefaults.sensor(for: $0).liftOffDistance }

        XCTAssertEqual(models.count, 6)
        XCTAssertEqual(Set(distances), [.oneMillimeter])
    }

    func testOlderX3ShipsWithRippleControlAndMotionSyncOff() {
        let units = KnownModel.olderUnits

        let options = units.map { FactoryDefaults.sensor(for: $0) }

        XCTAssertEqual(options[0], SensorOptions(angleSnap: false, rippleControl: false, motionSync: true))
        XCTAssertEqual(
            options[1],
            SensorOptions(angleSnap: false, rippleControl: false, motionSync: false, liftOffDistance: .oneMillimeter)
        )
    }
}

final class ReadBackTests: XCTestCase {
    func testSameSettingsInDifferentBytesCountAsStored() throws {
        let model = model(slot: 10)
        let isSame = try XCTUnwrap(model.holdSameSettings(as: .dpi))
        let sent = try XCTUnwrap(FactoryDefaults.report(.dpi, for: model))
        var returned = sent
        returned[7] = 0
        Checksum.write(into: &returned, at: 50)

        let result = isSame(sent, returned)

        XCTAssertNotEqual(sent[7], 0)
        XCTAssertTrue(result)
    }

    func testDifferentSettingsDoNotCountAsStored() throws {
        let model = model(slot: 10)
        let isSame = try XCTUnwrap(model.holdSameSettings(as: .dpi))
        let sent = try XCTUnwrap(FactoryDefaults.report(.dpi, for: model))
        var otherStage = sent
        otherStage[8] &+= 1
        Checksum.write(into: &otherStage, at: 50)
        var otherOption = sent
        otherOption[3] ^= 1
        Checksum.write(into: &otherOption, at: 50)
        var damaged = sent
        damaged[50] ^= 0xff

        let results = [otherStage, otherOption, damaged].map { isSame(sent, $0) }

        XCTAssertEqual(results, [false, false, false])
    }

    func testOnlyTheDPIReportIsComparedBySettings() {
        let keys: [ReportKey] = [.polling, .lighting, .buttons, .profiles]

        let comparisons = keys.map { Captured.model.holdSameSettings(as: $0) }

        XCTAssertTrue(comparisons.allSatisfy { $0 == nil })
    }
}
