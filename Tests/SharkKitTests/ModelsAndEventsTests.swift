import XCTest
@testable import SharkKit

final class KnownModelTests: XCTestCase {
    func testTableHasAll18Models() {
        let models = KnownModel.all

        let slots = models.map(\.slot)

        XCTAssertEqual(slots, Array(1...18))
        XCTAssertEqual(Set(models.map(\.id)).count, 18)
        XCTAssertEqual(Set(models.map(\.wiredProductID)).count, 18)
    }

    func testFindsAModelByStatusByteAndByProductID() {
        let statusByte: UInt8 = 0x10
        let productID = 0xfa61

        let byStatus = KnownModel.with(id: statusByte)
        let byProduct = KnownModel.with(wiredProductID: productID)

        XCTAssertEqual(byStatus, Captured.model)
        XCTAssertEqual(byProduct, Captured.model)
        XCTAssertEqual(byStatus?.displayName, "Attack Shark R1")
    }

    func testUnknownIdentifiersFindNothing() {
        let statusByte: UInt8 = 0xff
        let productID = MouseUSB.dongleProductID

        let byStatus = KnownModel.with(id: statusByte)
        let byProduct = KnownModel.with(wiredProductID: productID)

        XCTAssertNil(byStatus)
        XCTAssertNil(byProduct)
    }

    func testVersionReportRevealsAVariantBehindTheR1Identifiers() {
        let r1 = model(slot: 3)
        let variantX6: [UInt8] = [0x0b, 0x08, 0x01, 0x02, 0x81, 0x81, 0x81, 0x81]
        let variantX3: [UInt8] = [0x0b, 0x08, 0x01, 0x02, 0x80, 0x80, 0x80, 0x80]
        let realR1: [UInt8] = [0x0b, 0x08, 0x01, 0x07, 0x00, 0x00, 0x00, 0x00]

        let names = [variantX6, variantX3, realR1].map { r1.refined(byVersionReport: $0).name }

        XCTAssertEqual(names, ["X6", "X3", "R1"])
    }

    func testVersionReportThatFitsNoModelLeavesTheChoiceOpen() {
        let r1 = model(slot: 3)
        let realR1: [UInt8] = [0x0b, 0x08, 0x01, 0x07, 0x00, 0x00, 0x00, 0x00]
        let shiftedR1: [UInt8] = [0x0b, 0x08, 0x02, 0x01, 0x07, 0x00, 0x00, 0x00]
        let x3WithR1Identifiers: [UInt8] = [0x0b, 0x08, 0x10, 0x70, 0x83, 0x01, 0x05, 0x00]
        let x6WithR1Identifiers: [UInt8] = [0x0b, 0x0a, 0x01, 0x10, 0x40, 0x88, 0x01, 0x01]

        let recognized = [realR1, shiftedR1, x3WithR1Identifiers, x6WithR1Identifiers].map {
            r1.recognized(byVersionReport: $0)?.name
        }

        XCTAssertEqual(recognized, ["R1", "R1", nil, nil])
    }

    func testButtonReportNamesEachModelSharingTheR1Identifiers() {
        let r1 = model(slot: 3)
        let (variantX6, variantX3) = (KnownModel.variants[0], KnownModel.variants[1])
        let capturedR1 = Sample.reports[.buttons]!
        let capturedX3 = Captured.x3WithR1Identifiers[.buttons]!
        var reassignedX6 = variantX6.buttonLayout.defaultReport
        reassignedX6[3 + 4 * 3] = ButtonFunction.forward.binding.action
        var unfamiliar = capturedR1
        unfamiliar[3 + 16 * 3] = 0x02

        let recognized = [capturedR1, capturedX3, variantX6.buttonLayout.defaultReport, reassignedX6, unfamiliar].map {
            r1.recognized(byButtonReport: $0)
        }

        XCTAssertEqual(recognized, [r1, variantX3, variantX6, variantX6, nil])
    }

    func testModelWithItsOwnIdentifiersIsRecognizedWhateverItsVersionReport() {
        let x11 = model(slot: 4)

        let recognized = x11.recognized(byVersionReport: [0x0b, 0x08, 0x10, 0x70, 0x83, 0x01, 0x05, 0x00])

        XCTAssertEqual(recognized, x11)
    }

    func testVariantsWorkLikeTheModelInTheirSlot() {
        for unit in KnownModel.variants {
            let current = model(slot: unit.slot)

            let refinedAgain = unit.refined(byVersionReport: [])

            XCTAssertEqual(refinedAgain, unit)
            XCTAssertEqual(unit.dpiEncoding, current.dpiEncoding)
            XCTAssertEqual(unit.buttonLayout.defaults, current.buttonLayout.defaults)
            XCTAssertEqual(unit.buttonLayout.controls, current.buttonLayout.controls)
            XCTAssertEqual(unit.macroFormat, current.macroFormat)
        }
    }

    func testOnlyTheX3VariantHasALiftOffSetting() {
        let units = KnownModel.variants

        let layouts = units.map(\.sensorLayout)

        XCTAssertEqual(units.map(\.name), ["X6", "X3"])
        XCTAssertEqual(layouts, [.plainWithMotionSync, .separate])
        XCTAssertEqual(units.map(\.liftOffDistances.count), [0, 2])
    }

    func testBatteryLevelOfZeroIsNotABatteryReading() {
        let data: [UInt8] = [0x10, 0x40, 0x01, 0x00]

        let event = MouseEvent(data: data)

        XCTAssertEqual(event, .unknown(code: 0x40))
        XCTAssertEqual(MouseEvent.modelID(data: data), 0x10)
    }

    func testFullBatteryReadsOneHundredPercentWhateverTheLevel() {
        let data: [UInt8] = [0x10, 0x40, 0x02, 0x09]

        let event = MouseEvent(data: data)

        XCTAssertEqual(event, .battery(Battery(percent: 100, isCharging: false, isFull: true, status: 2)))
    }

    func testMouseOnItsCableIsChargingUnlessFull() {
        let idle = Battery(percent: 60, isCharging: false, isFull: false, status: 1)
        let full = Battery(percent: 100, isCharging: false, isFull: true, status: 2)

        let shown = [idle.connected(byCable: true), idle.connected(byCable: false), full.connected(byCable: true)]

        XCTAssertEqual(shown.map(\.isCharging), [true, false, false])
        XCTAssertEqual(shown.map(\.percent), [60, 60, 100])
    }

    func testLightButtonEventIsReadTheWayEachUnitSendsIt() {
        let r1 = Captured.model
        let variantX6 = KnownModel.variants[0]

        let modes = [r1.lightMode(fromEvent: 0x60), variantX6.lightMode(fromEvent: 0x06)]

        XCTAssertEqual(modes, [6, 6])
    }

    func testLiftOffValueTheModelLacksIsNotShown() {
        let x8Pro = model(slot: 13)
        let stored = blankDPIReport { $0[3] = 0x21 }

        let options = SensorOptions(report: stored, layout: x8Pro.sensorLayout, offering: x8Pro.liftOffDistances)
        let rewritten = options?.writeReport(basedOn: stored, layout: x8Pro.sensorLayout)

        XCTAssertNil(options?.liftOffDistance)
        XCTAssertEqual(options?.rippleControl, true)
        XCTAssertEqual(rewritten?[3], 0x21)
    }

    func testX3VariantLightColorDefaultsToBlue() {
        let units = KnownModel.variants

        let colors = units.map { FactoryDefaults.lighting(for: $0).color }

        XCTAssertEqual(colors, [RGB(r: 0x00, g: 0xff, b: 0x00), RGB(r: 0x00, g: 0x00, b: 0xff)])
    }

    func testOnlyThreeModelsHaveALightingEffect() {
        let models = KnownModel.all + KnownModel.variants

        let lit = models.filter(\.hasLighting)

        XCTAssertEqual(lit.map(\.name), ["X6", "R1", "X11", "X6"])
    }

    func testOnlyTheR1SharesItsIdentifiers() {
        let models = KnownModel.all

        let shared = models.filter { $0.candidates.count > 1 }

        XCTAssertEqual(shared.map(\.name), ["R1"])
        XCTAssertEqual(shared[0].candidates.map(\.name), ["R1", "X6", "X3"])
        XCTAssertEqual(KnownModel.variants.map(\.candidates.count), [1, 1])
    }

    func testOnlyVariantsCarryANoteSayingWhatTheyIdentifyAs() {
        let models = [Captured.model, KnownModel.variants[0], KnownModel.variants[1]]

        let notes = models.map(\.variantNote)

        XCTAssertEqual(notes, [
            nil,
            "X6 with the R1's identifiers, handled as table slot 1",
            "X3 with the R1's identifiers, handled as table slot 2",
        ])
    }

    func testOtherModelsAreNeverTakenForAVariant() {
        let marked: [UInt8] = [0x0b, 0x08, 0x01, 0x02, 0x81, 0x81, 0x81, 0x81]

        let changed = KnownModel.all.filter { $0.refined(byVersionReport: marked) != $0 }.map(\.slot)

        XCTAssertEqual(changed, [3])
    }

    func testOnlyTheThreeOldestModelsReportBatteryInTenths() {
        let slots = KnownModel.all.filter(\.batteryInTenths).map(\.slot)

        let fullOnX6 = model(slot: 1).batteryPercent(level: 10)

        XCTAssertEqual(slots, [1, 2, 3])
        XCTAssertEqual(fullOnX6, 100)
    }

    func testLiftOffChoicesExistExactlyWhereTheLayoutStoresOne() {
        for model in KnownModel.all {
            let layout = model.sensorLayout

            let hasChoices = !model.liftOffDistances.isEmpty

            XCTAssertEqual(hasChoices, layout.hasLiftOffDistance, "slot \(model.slot)")
        }
    }

    func testSettingsAreDecodedWithTheModelsOwnLayouts() {
        let x8Pro = model(slot: 13)
        var raw = Sample.reports
        raw[.polling] = [0x06, 0x09, 0x01, 0x74, 0x8b, 0, 0, 0, 0]
        raw[.dpi] = blankDPIReport { $0[3] = 0x11; $0[4] = 0x01 }

        let settings = MouseSettings(raw: raw, model: x8Pro)

        XCTAssertEqual(settings.polling?.hertz, 1000)
        XCTAssertEqual(settings.polling?.receiverHertz, 8000)
        XCTAssertEqual(
            settings.sensor,
            SensorOptions(
                angleSnap: false,
                rippleControl: true,
                motionSync: true,
                liftOffDistance: .twoMillimeters
            )
        )
    }

    func testMissingReportsLeaveSettingsEmptyRatherThanFailing() {
        let raw: RawReports = [.polling: Captured.polling]

        let settings = MouseSettings(raw: raw, model: Captured.model)

        XCTAssertEqual(settings.polling?.hertz, 1000)
        XCTAssertNil(settings.dpi)
        XCTAssertNil(settings.sensor)
        XCTAssertNil(settings.lighting)
    }
}

final class EventTests: XCTestCase {
    func testR1BatteryIsReportedInTenths() {
        let data = Sample.batteryEvent  // 10 10 40 03 0a without the report ID

        let event = MouseEvent(data: data)

        XCTAssertEqual(event, .battery(Battery(percent: 100, isCharging: true, isFull: false, status: 3)))
    }

    func testOtherModelsReportBatteryAsAPercentage() {
        let data: [UInt8] = [0x55, 0x40, 0x01, 0x40]

        let event = MouseEvent(data: data)

        XCTAssertEqual(event, .battery(Battery(percent: 64, isCharging: false, isFull: false, status: 1)))
    }

    func testBatteryLevelAboveTheScaleIsCapped() {
        let data: [UInt8] = [0x10, 0x40, 0x02, 0x0c]

        let event = MouseEvent(data: data)

        XCTAssertEqual(event, .battery(Battery(percent: 100, isCharging: false, isFull: true, status: 2)))
    }

    func testDecodesSettingChangesMadeOnTheMouse() {
        let stageChanged: [UInt8] = [0x10, 0x10, 0x03, 0x00]
        let pollingChanged: [UInt8] = [0x10, 0x20, 0x02, 0x00]
        let lightChanged: [UInt8] = [0x10, 0x70, 0x60, 0x00]

        let events = [stageChanged, pollingChanged, lightChanged].map { MouseEvent(data: $0) }

        XCTAssertEqual(events, [.dpiStage(2), .polling(code: 0x02), .lightMode(value: 0x60)])
    }

    func testDecodesTheMousesVerdictOnAWrite() {
        let accepted: [UInt8] = [0x55, 0x50, 0x00, 0x04]
        let rejected: [UInt8] = [0x55, 0x50, 0x01, 0x04]

        let events = [accepted, rejected].map { MouseEvent(data: $0) }

        XCTAssertEqual(
            events,
            [
                .commandResult(report: 0x04, accepted: true),
                .commandResult(report: 0x04, accepted: false),
            ]
        )
    }

    func testUnknownEventCodeIsKeptAsUnknown() {
        let data: [UInt8] = [0x10, 0x99, 0x00, 0x00]

        let event = MouseEvent(data: data)

        XCTAssertEqual(event, .unknown(code: 0x99))
    }

    func testModelByteIsTheFirstDataByte() {
        let data: [UInt8] = [0xbe, 0x40, 0x01, 0x32]

        let id = MouseEvent.modelID(data: data)

        XCTAssertEqual(id, 0xbe)
    }

    func testShortReportIsIgnored() {
        let data: [UInt8] = [0x10, 0x40]

        let event = MouseEvent(data: data)
        let id = MouseEvent.modelID(data: data)

        XCTAssertNil(event)
        XCTAssertNil(id)
    }
}
