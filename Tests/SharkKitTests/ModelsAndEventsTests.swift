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

    func testModelWithoutAProductNameIsCalledByItsNumber() {
        let unnamed = model(slot: 9)

        let name = unnamed.displayName

        XCTAssertEqual(name, "Attack Shark model 9")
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

        XCTAssertEqual(events, [.dpiStage(2), .polling(code: 0x02), .lightMode(6)])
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
