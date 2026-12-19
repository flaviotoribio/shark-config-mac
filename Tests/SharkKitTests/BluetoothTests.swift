import XCTest
@testable import SharkKit

final class BluetoothTests: XCTestCase {
    private func mouse(reports: RawReports = [:], changing change: (inout SimulatedMouse.Behavior) -> Void = { _ in }) -> SimulatedMouse {
        var behavior = SimulatedMouse.Behavior(answers: SimulatedMouse.everyReport)
        behavior.timeScale = 0
        behavior.isOnBluetooth = true
        change(&behavior)
        return SimulatedMouse(model: Captured.model, behavior: behavior, reports: reports)
    }

    func testSettingsBlockHoldsTheFourReportsOfTheProfileInUse() {
        let block = Captured.bluetoothSettings

        let reports = BluetoothFrame.reports(fromSettings: block, profile: 1)

        XCTAssertEqual(block.count, 118)
        XCTAssertEqual(Set(reports.keys), [.polling, .dpi, .lighting, .buttons])
        XCTAssertEqual(reports[.polling], [0x06, 0x09, 0x01, 0x01, 0xfe, 0x00, 0x00, 0x00, 0x00])
        XCTAssertEqual(reports[.lighting], bytes(fromHex: "05 0f 01 70 03 a8 00 ff 00 02 04 02 20 00 00"))
        XCTAssertEqual(reports[.dpi].flatMap { DPISettings(report: $0, encoding: Captured.encoding) }?.activeStage, 1)
        XCTAssertEqual(reports[.buttons].map { Array($0[3..<18]) }, bytes(fromHex: "02 00 00 03 00 00 04 00 00 0d 00 00 3c 00 00"))
    }

    func testEveryReportFromTheBlockPassesItsOwnCheck() {
        let reports = BluetoothFrame.reports(fromSettings: Captured.bluetoothSettings, profile: 3)

        let plausible = reports.map { ReadSpec.spec(for: $0.key).isPlausible($0.value) }
        let profiles = Set(reports.values.map { $0[2] })

        XCTAssertEqual(plausible, [true, true, true, true])
        XCTAssertEqual(profiles, [3])
    }

    func testButtonChecksumAboveOneByteIsCompleted() {
        var block = Captured.bluetoothSettings
        block[63] = 0x11
        block[65] = 0xff
        block[117] = 0x7e

        let buttons = BluetoothFrame.reports(fromSettings: block, profile: 1)[.buttons]

        XCTAssertEqual(buttons?.suffix(2), [0x01, 0x7e])
    }

    func testDamagedBlockGivesNoButtons() {
        var block = Captured.bluetoothSettings
        block[70] ^= 0x01

        let reports = BluetoothFrame.reports(fromSettings: block, profile: 1)

        XCTAssertNil(reports[.buttons])
        XCTAssertNotNil(reports[.dpi])
    }

    func testBlocksThatAreNotSettingsGiveNothing() {
        let blocks: [[UInt8]] = [[], [0xa0], Captured.bluetoothVersion, [0xa0] + [UInt8](repeating: 0, count: 200)]

        let reports = blocks.map { BluetoothFrame.reports(fromSettings: $0, profile: 1) }

        XCTAssertEqual(reports.map(\.count), [0, 0, 0, 0])
    }

    func testVersionAnswerBecomesAVersionReport() {
        let report = BluetoothFrame.versionReport(from: Captured.bluetoothVersion)

        XCTAssertEqual(report, [0x0b, 0x08, 0x01, 0x07, 0x00, 0x00, 0x00, 0x00])
        XCTAssertEqual(report.flatMap(FirmwareVersion.init(report:))?.text, "1.07")
        XCTAssertNil(BluetoothFrame.versionReport(from: Captured.bluetoothSettings))
    }

    func testPnPIDNamesTheR1() {
        let identity = BluetoothIdentity(pnpID: [0x02, 0x5e, 0x04, 0x40, 0x00, 0x00, 0x03])

        XCTAssertEqual(identity?.vendorID, 0x045e)
        XCTAssertEqual(identity?.productID, 0x0040)
        XCTAssertEqual(identity?.model, Captured.model)
    }

    func testPnPIDOfAnotherVendorNamesNoModel() {
        let identities = [BluetoothIdentity(pnpID: [0x02, 0x6d, 0x04, 0x40, 0x00, 0x00, 0x03]), BluetoothIdentity(pnpID: [0x02, 0x5e])]

        XCTAssertEqual(identities.map { $0?.model }, [nil, nil])
    }

    func testBatteryServiceLevelIsOnlyTakenWithinRange() {
        let levels: [Int?] = [64, 100, 101, nil]

        let batteries = levels.map { Battery(serviceLevel: $0)?.percent }

        XCTAssertEqual(batteries, [64, 100, nil, nil])
    }

    func testBluetoothDetailsAreListedAfterTheUsualRows() {
        var extras = BluetoothDetails(identifier: "FD8CD346")
        extras.pnpID = [0x02, 0x5e, 0x04, 0x40, 0x00, 0x00, 0x03]
        extras.signalStrength = -52
        extras.batteryLevel = 100
        let details = DeviceDetails(productName: "R1mouse1", vendorID: 0x045e, productID: 0x40, transport: "Bluetooth", bluetooth: extras)

        let rows = Dictionary(uniqueKeysWithValues: details.rows.map { ($0.label, $0.value) })

        XCTAssertEqual(details.kind, "Bluetooth Device")
        XCTAssertEqual(rows["Identifier"], "FD8CD346")
        XCTAssertEqual(rows["PnP ID"], "02 5e 04 40 00 00 03")
        XCTAssertEqual(rows["Signal Strength"], "-52 dBm")
        XCTAssertEqual(rows["Battery Service"], "100%")
        XCTAssertNil(rows["Services"])
    }

    func testShortIDFollowsTheBluetoothDeviceOrTheUSBPort() {
        let onBluetooth = DeviceDetails(vendorID: 0x045e, productID: 0x40, bluetooth: BluetoothDetails(identifier: "FD8CD346"))
        let samePort = [0x1d57, 0x1d57].map { DeviceDetails(vendorID: $0, productID: 0xfa60, locationID: 0x0110_0000) }
        let otherPort = DeviceDetails(vendorID: 0x1d57, productID: 0xfa60, locationID: 0x0120_0000)

        let ids = ([onBluetooth, onBluetooth] + samePort + [otherPort]).map(\.shortID)

        XCTAssertEqual(ids[0], ids[1])
        XCTAssertEqual(ids[2], ids[3])
        XCTAssertEqual(Set(ids).count, 3)
        XCTAssertTrue(ids.allSatisfy { $0.count == 6 })
    }

    func testEveryModelHasItsOwnBluetoothProductID() {
        let ids = KnownModel.all.map(\.bluetoothProductID)

        XCTAssertEqual(Set(ids).count, KnownModel.all.count)
        XCTAssertEqual(KnownModel.variants.map(\.bluetoothProductID), [0x40, 0x40])
    }

    func testMouseOnBluetoothIsReadWithoutFeatureReports() {
        let simulated = mouse(reports: Sample.reports)
        let connection = simulated.connect()

        let raw = connection.readAll(for: simulated.model)

        XCTAssertEqual(connection.transport, .bluetooth)
        XCTAssertEqual(connection.modelFromProductID, simulated.model)
        XCTAssertEqual(Set(raw.keys), [.version, .polling, .lighting, .dpi, .buttons])
        XCTAssertEqual(raw[.dpi], Sample.reports[.dpi])
        XCTAssertEqual(raw[.buttons], Sample.reports[.buttons])
    }

    func testMouseOnBluetoothIsRecognizedByItsButtons() {
        let r1 = mouse(reports: Sample.reports)
        let x3 = mouse(reports: Captured.x3WithR1Identifiers)

        let identified = [r1, x3].map { $0.connect().identify(Captured.model) }

        XCTAssertEqual(identified, [Captured.model, KnownModel.variants[1]])
    }

    func testChangeOverBluetoothIsStoredAndReadBack() throws {
        let simulated = mouse(reports: Sample.reports)
        var report = Captured.dpi
        report[24] = 0x02
        Checksum.write(into: &report, at: 50)

        let stored = try simulated.connect().apply(report, as: .dpi)

        XCTAssertEqual(stored, report)
        XCTAssertEqual(simulated.report(.dpi), report)
    }

    func testPollingProfilesAndMacrosAreNotWrittenOverBluetooth() {
        let connection = mouse(reports: Sample.reports).connect()

        let writable = ReportKey.allCases.filter(connection.canWrite)
        let errors = [
            thrownError { try connection.apply(Captured.polling, as: .polling) },
            thrownError { try connection.apply(ProfileSettings(current: 1, count: 1)) },
        ]

        XCTAssertEqual(Set(writable), [.dpi, .lighting, .buttons])
        XCTAssertEqual(errors.map { $0?.localizedDescription }, [
            MouseError.writeNotAllowed(report: 0x06).localizedDescription,
            MouseError.writeNotAllowed(report: 0x0c).localizedDescription,
        ])
    }

    func testVariantOnBluetoothIsNeverToldItHasOneProfile() throws {
        let variantX3 = KnownModel.variants[1]
        let simulated = mouse(reports: Captured.x3WithR1Identifiers)
        let connection = simulated.connect()
        connection.prepare(for: variantX3)
        var report = Captured.x3WithR1Identifiers[.dpi]!
        report[24] = 0x02
        Checksum.write(into: &report, at: 50)

        try connection.apply(report, as: .dpi)

        XCTAssertEqual(simulated.connect().readAll(for: variantX3)[.dpi], report)
    }

    func testSleepingMouseOnBluetoothAnswersNothing() {
        let simulated = mouse(reports: Sample.reports)
        simulated.isAsleep = true

        let raw = simulated.connect().readAll(for: simulated.model)

        XCTAssertTrue(raw.isEmpty)
    }
}
