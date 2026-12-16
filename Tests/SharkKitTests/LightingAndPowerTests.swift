import XCTest
@testable import SharkKit

final class SleepStepTests: XCTestCase {
    func testOneModelCountsItsSleepTimerInTenSeconds() throws {
        let models = KnownModel.all

        let steps = Dictionary(grouping: models, by: \.sleepStepSeconds).mapValues { $0.map(\.name) }

        XCTAssertEqual(steps[10], ["X3 Pro"])
        XCTAssertEqual(steps[30]?.count, 17)
    }

    func testSleepTimerRunsToHalfAnHourWhateverTheStep() throws {
        let report = Captured.lighting

        let power = try [30, 10].map { try XCTUnwrap(Lighting(report: report, sleepStepSeconds: $0)) }.map(PowerSettings.init)

        XCTAssertEqual(power.map(\.sleepSeconds), [30, 10])
        XCTAssertEqual(power.map(\.sleepStepRange), [1...60, 1...180])
    }

    func testSleepStepsBeyondTheModelsRangeAreRefused() throws {
        var half = PowerSettings(sleepSteps: 61, deepSleepMinutes: 10, debounceSteps: 4)
        var tenth = PowerSettings(sleepSteps: 61, deepSleepMinutes: 10, debounceSteps: 4, sleepStepSeconds: 10)

        let reports = [half.writeReport(basedOn: Captured.lighting), tenth.writeReport(basedOn: Captured.lighting)]
        half.sleepSteps = 60
        tenth.sleepSteps = 181

        XCTAssertNil(reports[0])
        XCTAssertEqual(reports[1]?[9], 61)
        XCTAssertNotNil(half.writeReport(basedOn: Captured.lighting))
        XCTAssertNil(tenth.writeReport(basedOn: Captured.lighting))
    }
}

final class LightingTests: XCTestCase {
    func testDecodesACapturedReport() throws {
        let report = Captured.lighting

        let lighting = try XCTUnwrap(Lighting(report: report))

        XCTAssertEqual(lighting.modeName, "Rainbow Wave")
        XCTAssertEqual(lighting.speed, 6)
        XCTAssertEqual(lighting.brightness, 8)
        XCTAssertEqual(lighting.color, RGB(r: 0, g: 0xff, b: 0))
        XCTAssertEqual(lighting.sleepSeconds, 30)
        XCTAssertEqual(lighting.deepSleepMinutes, 10)
        XCTAssertEqual(lighting.debounceMilliseconds, 8)
        XCTAssertTrue(lighting.checksumOK)
    }

    func testTruncatedReportIsRefused() {
        let report = Array(Captured.lighting.prefix(10))

        let lighting = Lighting(report: report)

        XCTAssertNil(lighting)
    }
}

final class PowerSettingsTests: XCTestCase {
    private func capturedPower() throws -> PowerSettings {
        PowerSettings(try XCTUnwrap(Lighting(report: Captured.lighting)))
    }

    func testUnchangedSettingsReproduceTheReport() throws {
        let power = try capturedPower()

        let report = power.writeReport(basedOn: Captured.lighting)

        XCTAssertEqual(report, Captured.lighting)
    }

    func testWritesTimersAndDebounceInTheMouseUnits() throws {
        var power = try capturedPower()
        power.sleepSteps = 4          // 2 minutes
        power.deepSleepMinutes = 37   // 0x25: split across two half-bytes
        power.debounceSteps = 5       // 10 ms

        let report = try XCTUnwrap(power.writeReport(basedOn: Captured.lighting))

        let lighting = try XCTUnwrap(Lighting(report: report))
        XCTAssertEqual(lighting.sleepSeconds, 120)
        XCTAssertEqual(lighting.deepSleepMinutes, 37)
        XCTAssertEqual(lighting.debounceMilliseconds, 10)
        XCTAssertEqual(report[4] >> 4, 0x2)
        XCTAssertEqual(report[5] >> 4, 0x5)
        XCTAssertTrue(ReadSpec.lighting.isPlausible(report))
    }

    func testLightingValuesAreLeftAlone() throws {
        var power = try capturedPower()
        power.deepSleepMinutes = 60

        let report = try XCTUnwrap(power.writeReport(basedOn: Captured.lighting))

        let before = try XCTUnwrap(Lighting(report: Captured.lighting))
        XCTAssertEqual(LightingEffect(try XCTUnwrap(Lighting(report: report))), LightingEffect(before))
    }

    func testValuesOutsideTheSupportedRangesAreRefused() throws {
        var tooShort = try capturedPower()
        var tooLong = try capturedPower()
        var tooQuick = try capturedPower()
        tooShort.sleepSteps = 0
        tooLong.deepSleepMinutes = 61
        tooQuick.debounceSteps = 1

        let reports = [tooShort, tooLong, tooQuick].map { $0.writeReport(basedOn: Captured.lighting) }

        XCTAssertEqual(reports, [nil, nil, nil])
    }
}

final class LightingEffectTests: XCTestCase {
    private func capturedEffect() throws -> LightingEffect {
        LightingEffect(try XCTUnwrap(Lighting(report: Captured.lighting)))
    }

    func testUnchangedEffectReproducesTheReport() throws {
        let effect = try capturedEffect()

        let report = effect.writeReport(basedOn: Captured.lighting)

        XCTAssertEqual(report, Captured.lighting)
    }

    func testWritesModeSpeedBrightnessAndColor() throws {
        var effect = try capturedEffect()
        effect.mode = 2
        effect.speed = 8
        effect.brightness = 3
        effect.color = RGB(r: 1, g: 2, b: 3)

        let report = try XCTUnwrap(effect.writeReport(basedOn: Captured.lighting))

        XCTAssertEqual(report[3] >> 4, 2)
        XCTAssertEqual(report[4] & 0x0f, 1)  // speed is stored inverted: 9 - 8
        XCTAssertEqual(report[5] & 0x0f, 3)
        XCTAssertEqual(Array(report[6...8]), [1, 2, 3])
        XCTAssertTrue(ReadSpec.lighting.isPlausible(report))
    }

    func testPowerValuesAreLeftAlone() throws {
        var effect = try capturedEffect()
        effect.brightness = 1
        effect.speed = 1

        let report = try XCTUnwrap(effect.writeReport(basedOn: Captured.lighting))

        let before = PowerSettings(try XCTUnwrap(Lighting(report: Captured.lighting)))
        XCTAssertEqual(PowerSettings(try XCTUnwrap(Lighting(report: report))), before)
    }

    func testValuesOutOfRangeAreRefused() throws {
        var badMode = try capturedEffect()
        var badSpeed = try capturedEffect()
        var badBrightness = try capturedEffect()
        badMode.mode = Lighting.modeNames.count
        badSpeed.speed = 9
        badBrightness.brightness = 0

        let reports = [badMode, badSpeed, badBrightness].map { $0.writeReport(basedOn: Captured.lighting) }

        XCTAssertEqual(reports, [nil, nil, nil])
    }
}
