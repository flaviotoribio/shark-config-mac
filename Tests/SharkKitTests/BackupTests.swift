import XCTest
@testable import SharkKit

final class BackupTests: XCTestCase {
    private let savedAt = Date(timeIntervalSince1970: 1_800_000_000)

    private func backup(
        model: KnownModel = Captured.model,
        reports: RawReports = Sample.reports,
        macros: [Int: [[UInt8]]] = [:]
    ) -> Backup {
        Backup(
            model: model,
            deviceName: Sample.deviceName,
            firmware: "1.07",
            savedAt: savedAt,
            profileSettings: ProfileSettings(current: 2, count: 5),
            profiles: [1: reports, 2: reports],
            macros: macros,
            gameMode: true
        )
    }

    private func plan(for saved: Backup, on model: KnownModel = Captured.model) throws -> Backup.RestorePlan {
        try saved.restorePlan(on: model, current: [1: Sample.reports, 2: Sample.reports], profileInUse: 2)
    }

    private var storedMacro: [UInt8] {
        let key = Macro.Input.key(KeyboardKey(usage: 0x04)!)
        let macro = Macro(steps: [Macro.Step(input: key, isPress: true, delay: 50), Macro.Step(input: key, isPress: false, delay: 50)])
        var report = MacroFormat.standard.reports(for: macro, number: 8)![0]
        report.swapAt(129, 130)
        return report
    }

    private func versionOneFile(modelName: String) -> Data {
        let reports = Sample.reports.map { "\"\($0.rawValue)\": \"\(hexString($1))\"" }.joined(separator: ",")
        return Data(#"{"format":"attack-shark-backup","formatVersion":1,"model":"\#(modelName)","reports":{\#(reports)}}"#.utf8)
    }

    func testBackupSavedUnderAVariantsFormerNameStillFitsIt() throws {
        let variantX3 = KnownModel.variants[1]
        var saved = backup(model: variantX3)
        saved.modelName = "Attack Shark X3 (older version)"
        let restored = try Backup(data: saved.data())

        let error = thrownError { try self.plan(for: restored, on: variantX3) }

        XCTAssertNil(error)
    }

    func testBackupOfAModelThatSharesItsIdentifiersOnlyFitsThatModel() throws {
        let r1 = Captured.model
        let variantX3 = KnownModel.variants[1]
        let fromR1 = try Backup(data: backup(model: r1).data())
        let fromVariantX3 = try Backup(data: backup(model: variantX3).data())

        let errors = [
            thrownError { try self.plan(for: fromR1, on: variantX3) },
            thrownError { try self.plan(for: fromVariantX3, on: r1) },
            thrownError { try self.plan(for: fromR1, on: r1) },
        ]

        XCTAssertEqual(errors[0] as? Backup.RestoreError, .otherModel("Attack Shark R1"))
        XCTAssertEqual(errors[1] as? Backup.RestoreError, .otherModel("Attack Shark X3"))
        XCTAssertNil(errors[2])
    }

    func testSurvivesBeingSavedAndLoaded() throws {
        let original = backup(macros: [8: [storedMacro]])

        let loaded = try Backup(data: original.data())

        XCTAssertEqual(loaded, original)
    }

    func testAnotherJSONFileIsNotABackup() {
        let data = Data(#"{"reports": {}}"#.utf8)

        let error = thrownError { try Backup(data: data) }

        XCTAssertEqual(error as? Backup.RestoreError, .notABackup)
    }

    func testFileFromANewerVersionIsRefused() {
        let data = Data(#"{"format":"attack-shark-backup","formatVersion":3,"profiles":{}}"#.utf8)

        let error = thrownError { try Backup(data: data) }

        XCTAssertEqual(error as? Backup.RestoreError, .newerVersion(3))
    }

    func testFieldsAddedLaterAreIgnored() throws {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: backup().data()) as? [String: Any])
        object["somethingNew"] = ["a": 1]

        let loaded = try Backup(data: JSONSerialization.data(withJSONObject: object))

        XCTAssertEqual(loaded, backup())
    }

    func testVersionOneFileRestoresIntoTheProfileInUse() throws {
        let saved = try Backup(data: versionOneFile(modelName: Captured.model.displayName))

        let plan = try plan(for: saved)

        XCTAssertEqual(saved.scope, .oneProfile)
        XCTAssertNil(plan.profileSettings)
        XCTAssertEqual(plan.writes.map(\.profile), [2, 2, 2, 2])
        XCTAssertEqual(plan.writes.map(\.key), [.polling, .lighting, .dpi, .buttons])
    }

    func testRestoresEveryProfileInOrder() throws {
        let saved = backup()

        let plan = try plan(for: saved)

        XCTAssertEqual(plan.profileSettings, ProfileSettings(current: 2, count: 5))
        XCTAssertEqual(plan.writes.map(\.profile), [1, 1, 1, 1, 2, 2, 2, 2])
        XCTAssertEqual(plan.writes.prefix(4).map(\.report), [Captured.polling, Captured.lighting, Captured.dpi, Captured.buttons])
        XCTAssertEqual(plan.gameMode, true)
    }

    func testStoredMacroIsSentWithAFreshChecksum() throws {
        let saved = backup(macros: [8: [storedMacro]])

        let plan = try plan(for: saved)

        XCTAssertEqual(plan.macros, [MacroFormat.standard.writable(storedMacro)])
        XCTAssertEqual(plan.macros.first?[129...], [storedMacro[130], storedMacro[129]])
    }

    func testMacroUnderANumberNoButtonOwnsIsRefused() {
        var report = storedMacro
        report[2] = 12
        let saved = backup(macros: [12: [report]])

        let error = thrownError { try plan(for: saved) }

        XCTAssertEqual(error as? Backup.RestoreError, .damaged(.macro))
    }

    func testBackupFromAnotherModelIsRefused() {
        let saved = backup(model: model(slot: 4))

        let error = thrownError { try plan(for: saved) }

        XCTAssertEqual(error as? Backup.RestoreError, .otherModel(model(slot: 4).displayName))
    }

    func testVersionOneFileFromAnotherModelIsRefused() throws {
        let saved = try Backup(data: versionOneFile(modelName: "Another Mouse"))

        let error = thrownError { try plan(for: saved) }

        XCTAssertEqual(error as? Backup.RestoreError, .otherModel("Another Mouse"))
    }

    func testReportWithABadChecksumIsRefused() {
        var reports = Sample.reports
        reports[.dpi]![8] ^= 0xff
        let saved = backup(reports: reports)

        let error = thrownError { try plan(for: saved) }

        XCTAssertEqual(error as? Backup.RestoreError, .damaged(.dpi))
    }

    func testPollingCodeTheModelDoesNotUseIsRefused() {
        var reports = Sample.reports
        reports[.polling] = [0x06, 0x09, 0x01, 0x40, 0xbf, 0x00, 0x00, 0x00, 0x00]
        let saved = backup(reports: reports)

        let error = thrownError { try plan(for: saved) }

        XCTAssertEqual(error as? Backup.RestoreError, .damaged(.polling))
    }

    func testButtonsWithoutALeftClickAreRefused() {
        var reports = Sample.reports
        reports[.buttons]![3] = 0x03
        Checksum.write(into: &reports[.buttons]!, at: 57)
        let saved = backup(reports: reports)

        let error = thrownError { try plan(for: saved) }

        XCTAssertEqual(error as? Backup.RestoreError, .unsafeButtons)
    }

    func testButtonsThatMoveTheModeKeyAreRefused() {
        var reports = Sample.reports
        reports[.buttons]![15] = 0x05
        reports[.buttons]![24] = 0x3c
        Checksum.write(into: &reports[.buttons]!, at: 57)
        let saved = backup(reports: reports)

        let error = thrownError { try plan(for: saved) }

        XCTAssertEqual(error as? Backup.RestoreError, .unsafeButtons)
    }

    func testButtonsAreLeftOutForAModelThatDoesNotReturnThem() throws {
        let other = model(slot: 1)
        let saved = backup(model: other)

        let plan = try plan(for: saved, on: other)

        XCTAssertFalse(plan.writes.map(\.key).contains(.buttons))
    }
}
