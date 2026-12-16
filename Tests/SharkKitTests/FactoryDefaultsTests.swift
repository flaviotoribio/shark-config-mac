import XCTest
@testable import SharkKit

final class FactoryDefaultsTests: XCTestCase {
    /// Profile 5 of a real R1 that had never been changed
    private let untouched: RawReports = [
        .polling: bytes("06 09 05 01 fe 00 00 00 00"),
        .lighting: bytes("05 0f 05 70 03 a8 00 ff 00 01 04 02 1f 00 00"),
        .dpi: bytes("04 38 05 00 01 3f 20 20 12 25 38 4b 75 d3 00 00 00 00 00 00 00 00 00 00 02 ff 00 00 00 ff 00 00 "
            + "00 ff ff ff 00 00 ff ff ff 00 ff ff 40 00 ff ff ff 02 0f b9 00 00 00 00"),
        .buttons: bytes("08 3b 05 02 00 00 03 00 00 04 00 00 0d 00 00 3c 00 00 00 00 00 06 00 00 05 00 00 00 00 00 00 "
            + "00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 09 00 00 0a 00 00 00 70"),
    ]

    private static func bytes(_ hex: String) -> [UInt8] {
        hex.split(separator: " ").map { UInt8($0, radix: 16)! }
    }

    private func settings(_ reports: [(key: ReportKey, report: [UInt8])]) -> [ReportKey: [UInt8]] {
        Dictionary(uniqueKeysWithValues: reports.map { ($0.key, Array($0.report[ReadSpec.spec(for: $0.key).settingsRange])) })
    }

    func testUntouchedR1ProfileAlreadyHoldsTheDefaults() throws {
        let current = untouched

        let reports = try XCTUnwrap(FactoryDefaults.reports(for: Captured.model, current: current))

        for (key, report) in reports {
            let range = ReadSpec.spec(for: key).settingsRange
            XCTAssertEqual(report[range], current[key]![range], "\(key)")
        }
    }

    func testChangedR1ProfileGoesBackToTheDefaults() throws {
        var changed = untouched
        let draft = DPIDraft(
            stages: Array(repeating: .init(dpi: 400, color: RGB(r: 1, g: 2, b: 3)), count: 8),
            stageCount: 2,
            activeStage: 0
        )
        changed[.dpi] = try XCTUnwrap(draft.writeReport(basedOn: untouched[.dpi]!, encoding: Captured.encoding))
        changed[.buttons] = try ButtonSettings.writeReport(
            basedOn: untouched[.buttons]!,
            assigning: ButtonFunction.mute.binding,
            toSlot: 8,
            layout: Captured.layout
        ).get()

        let reports = try XCTUnwrap(FactoryDefaults.reports(for: Captured.model, current: changed))

        XCTAssertEqual(settings(reports), settings(untouched.filter { $0.key != .version }.map { ($0.key, $0.value) }))
    }

    func testResetLeavesLightingAlone() throws {
        var current = untouched
        let effect = try XCTUnwrap(Lighting(report: untouched[.lighting]!).map(LightingEffect.init))
        var changedEffect = effect
        changedEffect.brightness = 3
        current[.lighting] = try XCTUnwrap(changedEffect.writeReport(basedOn: untouched[.lighting]!))

        let reports = try XCTUnwrap(FactoryDefaults.reports(for: Captured.model, current: current))

        let lighting = try XCTUnwrap(reports.first { $0.key == .lighting }.flatMap { Lighting(report: $0.report) })
        XCTAssertEqual(lighting.brightness, 3)
    }

    func testEveryModelsDefaultStagesAreValuesItOffers() {
        let models = KnownModel.all

        let stages = models.map { FactoryDefaults.stages(for: $0) }

        for (model, values) in zip(models, stages) {
            XCTAssertEqual(values.count, 6, model.displayName)
            XCTAssertEqual(values, values.sorted(), model.displayName)
            XCTAssertTrue(values.allSatisfy(model.dpiEncoding.values.contains), model.displayName)
            XCTAssertLessThanOrEqual(values.last!, model.maximumDPI, model.displayName)
        }
    }

    func testModelsThatShipDifferentlyKeepTheirOwnDefaults() throws {
        let models = [model(slot: 1), model(slot: 2)]

        let first = FactoryDefaults.sensor(for: models[0])
        let second = FactoryDefaults.sensor(for: models[1])
        let fastColors = FactoryDefaults.dpi(for: model(slot: 8)).stages.map(\.color)

        XCTAssertEqual(first, SensorOptions(angleSnap: false, rippleControl: false, motionSync: true))
        XCTAssertEqual(second, SensorOptions(angleSnap: false, rippleControl: true, motionSync: true))
        XCTAssertEqual(fastColors[3], RGB(r: 0x00, g: 0xff, b: 0xff))
        XCTAssertEqual(fastColors[4], RGB(r: 0xff, g: 0xff, b: 0x00))
    }

    func testR1DefaultStages() {
        let model = Captured.model

        let stages = FactoryDefaults.stages(for: model)

        XCTAssertEqual(stages, [800, 1600, 2400, 3200, 5000, 18000])
    }

    func testModelThatCannotReportButtonsGetsItsWholeDefaultLayout() throws {
        let x11 = model(slot: 4)

        let report = try XCTUnwrap(FactoryDefaults.buttons(for: x11, current: nil))

        XCTAssertEqual(Array(report[3..<27]), Self.bytes("02 00 00 03 00 00 04 00 00 01 00 00 01 00 00 0d 00 00 06 00 00 05 00 00"))
        XCTAssertEqual(Array(report[51..<57]), Self.bytes("09 00 00 0a 00 00"))
        XCTAssertTrue(Checksum.matches(report, at: 57))
    }
}

final class ButtonLayoutTests: XCTestCase {
    func testEveryModelHasALeftClickAndOnlyAssignableControls() {
        let models = KnownModel.all

        let layouts = models.map(\.buttonLayout)

        for (model, layout) in zip(models, layouts) {
            XCTAssertEqual(layout.defaults.count, ButtonSettings.slotCount, model.displayName)
            XCTAssertEqual(layout.controls.first.map { layout.defaultBinding(forSlot: $0.slot).function }, .leftClick)
            XCTAssertGreaterThanOrEqual(layout.controls.count, 5, model.displayName)
            XCTAssertFalse(layout.controls.contains { layout.defaultBinding(forSlot: $0.slot).isModeKey }, model.displayName)
            XCTAssertEqual(Set(layout.controls.map(\.slot)).count, layout.controls.count, model.displayName)
        }
    }

    func testButtonsOnOfferAreTheOnesEachModelLetsYouReassign() {
        let models = KnownModel.all

        let slots = models.map { $0.buttonLayout.controls.map(\.slot) }

        XCTAssertEqual(slots[0], [1, 2, 3, 7, 8, 5, 6])
        XCTAssertEqual(slots[2], [1, 2, 3, 7, 8, 4])
        XCTAssertEqual(slots[5], [1, 2, 3, 6, 5, 4])
        XCTAssertEqual(slots[16], [1, 2, 3, 5, 4])
        for index in [1, 3, 4, 7, 9] { XCTAssertEqual(slots[index], [1, 2, 3, 7, 8], models[index].name) }
        for index in [6, 8, 10, 11, 12, 13, 14] { XCTAssertEqual(slots[index].sorted(), [1, 2, 3, 5, 6], models[index].name) }
        for index in [15, 17] { XCTAssertEqual(slots[index], [1, 2, 3, 4, 5], models[index].name) }
    }

    func testThreeModelsRepeatTheirButtonsInTheCombinedReport() {
        let models = KnownModel.all

        let repeating = models.filter(\.buttonLayout.isInCombinedReport)

        XCTAssertEqual(repeating.map(\.name), ["V3 Pro", "V6", "V3"])
        XCTAssertFalse(repeating.contains(where: \.readsButtons))
    }

    func testOnlyTheR1ReportsItsButtons() {
        let models = KnownModel.all

        let readable = models.filter(\.readsButtons)

        XCTAssertEqual(readable, [Captured.model])
    }

    func testChangeOnAnUnreadableModelStartsFromItsDefaults() throws {
        let layout = model(slot: 4).buttonLayout

        let report = try ButtonSettings.writeReport(
            basedOn: layout.defaultReport,
            assigning: ButtonFunction.mute.binding,
            toSlot: 7,
            layout: layout
        ).get()

        let buttons = try XCTUnwrap(ButtonSettings(report: report))
        XCTAssertEqual(buttons.binding(forSlot: 7)?.function, .mute)
        XCTAssertEqual(buttons.binding(forSlot: 8)?.function, .back)
        XCTAssertEqual(buttons.binding(forSlot: 1)?.function, .leftClick)
    }
}
