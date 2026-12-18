import XCTest
@testable import SharkKit

/// The connection's reads and writes, run against mice that misbehave in known ways
final class SimulatedMouseTests: XCTestCase {
    private func mouse(
        slot: Int = 3,
        answers: Set<ReportKey> = SimulatedMouse.everyReport,
        version: [UInt8] = [0x0b, 0x08, 0x01, 0x07, 0x00, 0x00, 0x00, 0x00],
        reports: RawReports = [:],
        changing change: (inout SimulatedMouse.Behavior) -> Void = { _ in }
    ) -> SimulatedMouse {
        var behavior = SimulatedMouse.Behavior(answers: answers)
        behavior.timeScale = 0
        change(&behavior)
        return SimulatedMouse(model: model(slot: slot), behavior: behavior, versionReport: version, reports: reports)
    }

    func testCombinedReportIsBuiltLikeARealOne() {
        let parts = Sample.reports

        let combined = SimulatedMouse.combined(from: parts, profile: 1)

        XCTAssertEqual(combined, Sample.reports[.combined])
    }

    func testMouseThatAnswersEverythingIsReadWhole() {
        let simulated = mouse(reports: Sample.reports)

        let raw = simulated.connect().readAll(for: Captured.model)

        XCTAssertEqual(raw[.dpi], Captured.dpi)
        XCTAssertEqual(raw[.buttons], Captured.buttons)
        XCTAssertEqual(Set(raw.keys), [.version, .polling, .lighting, .dpi, .buttons, .profiles])
    }

    func testSilentMouseReturnsNothingAndIsNotAnError() {
        let simulated = mouse(slot: 4, answers: [])

        let raw = simulated.connect().readAll(for: simulated.model)

        XCTAssertEqual(raw, [:])
    }

    func testMissingReportsAreLeftOutAndTheRestIsKept() {
        let simulated = mouse(answers: [.version, .polling, .buttons, .profiles])

        let raw = simulated.connect().readAll(for: simulated.model)

        XCTAssertEqual(Set(raw.keys), [.version, .polling, .buttons, .profiles])
    }

    func testMissingReportsAreTakenFromTheCombinedReport() {
        let simulated = mouse(answers: [.version, .polling, .combined], reports: Sample.reports)

        let raw = simulated.connect().readAll(for: Captured.model)

        XCTAssertEqual(raw[.dpi], Captured.dpi)
        XCTAssertEqual(raw[.lighting], Captured.lighting)
        XCTAssertEqual(raw[.buttons], Captured.buttons)
    }

    func testButtonsOfAModelThatRepeatsThemComeFromTheCombinedReport() throws {
        let v3 = model(slot: 18)
        var buttons = v3.buttonLayout.defaultReport
        buttons = try ButtonSettings.writeReport(basedOn: buttons, assigning: ButtonFunction.mute.binding, toSlot: 5, layout: v3.buttonLayout).get()
        let simulated = mouse(slot: 18, answers: [.version, .polling, .lighting, .dpi, .combined], reports: [.buttons: buttons])

        let raw = simulated.connect().readAll(for: v3)

        XCTAssertEqual(raw[.buttons].flatMap(ButtonSettings.init(report:))?.binding(forSlot: 5)?.function, .mute)
    }

    func testOtherProfilesAreReadWithTheirOwnNumber() {
        let simulated = mouse()

        let raw = simulated.connect().readAll(for: simulated.model, profile: 4)

        XCTAssertEqual(raw[.dpi]?[2], 4)
        XCTAssertEqual(raw[.buttons]?[2], 4)
    }

    func testVersionReportTellsAnOlderUnitApart() {
        let r1 = Captured.model
        let marked: [UInt8] = [0x0b, 0x08, 0x01, 0x02, 0x80, 0x80, 0x80, 0x80]
        let older = mouse(answers: SimulatedMouse.everyReport.subtracting([.buttons]), version: marked)
        let current = mouse()

        let models = [older, current].map { $0.connect().identify(r1)?.name }

        XCTAssertEqual(models, ["X3 (older version)", "R1"])
    }

    func testButtonsAndVersionReportNamingDifferentModelsLeaveTheChoiceOpen() {
        let simulated = mouse(version: [0x0b, 0x08, 0x01, 0x02, 0x81, 0x81, 0x81, 0x81], reports: Captured.x3WithR1Identifiers)

        let identified = simulated.connect().identify(simulated.model)

        XCTAssertNil(identified)
    }

    func testMouseThatSharesIdentifiersAndHidesItsVersionIsNotGuessed() {
        let r1 = Captured.model
        let unknown = mouse(answers: [.polling, .lighting, .dpi])
        let single = mouse(slot: 4, answers: [])

        let models = (unknown.connect().identify(r1), single.connect().identify(single.model))

        XCTAssertNil(models.0)
        XCTAssertEqual(models.1, single.model)
    }

    func testChangeIsReadBackFromTheMouse() throws {
        let simulated = mouse()
        let connection = simulated.connect()
        var report = try XCTUnwrap(simulated.report(.polling))
        report = try XCTUnwrap(Polling(report: report, scheme: .standard)?.writeReport(hertz: 500))

        let stored = try connection.apply(report, as: .polling)

        XCTAssertEqual(stored, simulated.report(.polling))
        XCTAssertEqual(Polling(report: stored, scheme: .standard)?.hertz, 500)
    }

    func testChangeTheMouseDoesNotStoreIsReported() throws {
        let simulated = mouse { $0.storesWrites = false }
        var report = try XCTUnwrap(simulated.report(.polling))
        report = try XCTUnwrap(Polling(report: report, scheme: .standard)?.writeReport(hertz: 500))

        let error = thrownError { try simulated.connect().apply(report, as: .polling) }

        guard case .notApplied = error as? MouseError else { return XCTFail("\(String(describing: error))") }
    }

    func testChangeThatCannotBeReadBackIsConfirmedByTheStatusReply() throws {
        let simulated = mouse(slot: 4, answers: [])
        let report = try XCTUnwrap(FactoryDefaults.report(.dpi, for: simulated.model))

        let stored = try simulated.connect().apply(report, as: .dpi)

        XCTAssertEqual(stored, report)
        XCTAssertEqual(simulated.report(.dpi), report)
    }

    func testRejectedAndUnansweredChangesAreToldApart() throws {
        let rejecting = mouse(slot: 4, answers: []) { $0.acceptsWrites = false }
        let mute = mouse(slot: 4, answers: []) { $0.repliesToWrites = false }
        let report = try XCTUnwrap(FactoryDefaults.report(.dpi, for: rejecting.model))

        let errors = [rejecting, mute].map { simulated in thrownError { try simulated.connect().apply(report, as: .dpi) } }

        guard case .notApplied = errors[0] as? MouseError else { return XCTFail("\(String(describing: errors[0]))") }
        guard case .notConfirmed = errors[1] as? MouseError else { return XCTFail("\(String(describing: errors[1]))") }
    }

    func testOlderUnitIsNamedItsOneProfileBeforeEachChange() throws {
        let olderX3 = KnownModel.olderUnits[1]
        let simulated = mouse(answers: [.polling, .dpi]) { $0.needsPreamble = true }
        let connection = simulated.connect()
        let report = try XCTUnwrap(FactoryDefaults.report(.dpi, for: olderX3))
        let unprepared = thrownError { try connection.apply(report, as: .dpi) }
        DebugLog.shared.isEnabled = true
        defer { DebugLog.shared.isEnabled = false }

        connection.prepare(for: olderX3)
        let stored = try connection.apply(report, as: .dpi)

        XCTAssertNotNil(unprepared)
        XCTAssertEqual(stored, simulated.report(.dpi))
        XCTAssertTrue(DebugLog.shared.text.contains("SET 0c 0a 01 fe 01 fe 00 00 00 00"))
    }

    func testOnlyOlderUnitsAreSentThePreamble() {
        let models = KnownModel.all + KnownModel.olderUnits

        let needing = models.filter(\.needsWritePreamble)

        XCTAssertEqual(needing, KnownModel.olderUnits)
    }

    func testOlderUnitWithSeveralProfilesKeepsThem() throws {
        let olderX3 = KnownModel.olderUnits[1]
        let simulated = mouse(reports: Captured.x3WithR1Identifiers) { $0.needsPreamble = true }
        let connection = simulated.connect()
        _ = try connection.apply(ProfileSettings(current: 2, count: 5))
        connection.prepare(for: olderX3)
        _ = connection.readAll(for: olderX3, profile: 2)
        var report = try XCTUnwrap(simulated.report(.dpi))
        report[2] = 2
        DebugLog.shared.isEnabled = true
        defer { DebugLog.shared.isEnabled = false }

        _ = try connection.apply(report, as: .dpi, profile: 2)

        let profiles = connection.readReport(.profiles).flatMap(ProfileSettings.init(report:))
        XCTAssertEqual(profiles, ProfileSettings(current: 2, count: 5))
        XCTAssertTrue(DebugLog.shared.text.contains("SET 0c 0a 02 fd 05 fa 00 00 00 00"))
    }

    func testMouseWithAnUnfamiliarVersionReportIsNotTakenForAnR1() {
        let answers = SimulatedMouse.everyReport.subtracting([.buttons])
        let version = Captured.x3WithR1Identifiers[.version]!
        let simulated = mouse(answers: answers, version: version, reports: Captured.x3WithR1Identifiers)

        let identified = simulated.connect().identify(simulated.model)

        XCTAssertNil(identified)
    }

    func testReportsDroppedOnceAreAskedForAgainInTheSameRead() {
        let simulated = mouse { $0.slowToAnswer = [.polling, .lighting] }

        let raw = simulated.connect().readAll(for: simulated.model)

        XCTAssertEqual(Set(raw.keys), SimulatedMouse.everyReport)
    }

    func testFirmwareComesFromTheVersionReportBeforeTheDeviceRelease() {
        let r1 = mouse().connect()
        let settings = MouseSettings(raw: r1.readAll(for: model(slot: 3)), model: model(slot: 3))

        let versions = [r1.firmware(from: settings)?.text, r1.firmware(from: nil)?.text]

        XCTAssertEqual(versions, ["1.07", nil])
    }

    func testFixedButtonsTellTheX3FromTheR1() {
        let simulated = mouse(version: Captured.x3WithR1Identifiers[.version]!, reports: Captured.x3WithR1Identifiers)

        let identified = simulated.connect().identify(simulated.model)

        XCTAssertEqual(identified, KnownModel.olderUnits[1])
    }

    func testR1WithTheNewerVersionReportIsStillAnR1() {
        let simulated = mouse(version: [0x0b, 0x0a, 0x10, 0x00, 0x83, 0x01, 0x01, 0x00], reports: Sample.reports)

        let identified = simulated.connect().identify(simulated.model)

        XCTAssertEqual(identified, simulated.model)
    }

    func testCapturedX3ReadsWithItsFactorySettings() {
        let olderX3 = KnownModel.olderUnits[1]
        let simulated = mouse(version: Captured.x3WithR1Identifiers[.version]!, reports: Captured.x3WithR1Identifiers)

        let raw = simulated.connect().readAll(for: olderX3)
        let settings = MouseSettings(raw: raw, model: olderX3)

        XCTAssertEqual(settings.dpi?.stages.prefix(5).map(\.dpi), [800, 1600, 2400, 3200, 5000])
        XCTAssertEqual(settings.profiles, ProfileSettings(current: 1, count: 5))
        XCTAssertNil(settings.version)
        XCTAssertEqual(raw[.buttons], Captured.x3WithR1Identifiers[.buttons])
    }

    func testModelWithProfilesKeepsThemAcrossAChange() throws {
        let simulated = mouse()
        let connection = simulated.connect()
        connection.prepare(for: simulated.model)
        var report = try XCTUnwrap(simulated.report(.polling))
        report = try XCTUnwrap(Polling(report: report, scheme: .standard)?.writeReport(hertz: 500))

        _ = try connection.apply(report, as: .polling)

        let profiles = connection.readReport(.profiles).flatMap(ProfileSettings.init(report:))
        XCTAssertEqual(profiles?.count, 5)
    }

    func testSleepingMouseAnswersNothing() {
        let simulated = mouse()
        let connection = simulated.connect()
        let awake = connection.readAll(for: simulated.model)
        simulated.isAsleep = true

        let asleep = connection.readAll(for: simulated.model)

        XCTAssertFalse(awake.isEmpty)
        XCTAssertEqual(asleep, [:])
    }

    func testMouseThatFallsAsleepIsNotMistakenForOneThatLacksReports() {
        let simulated = mouse()
        let connection = simulated.connect()
        _ = connection.readAll(for: simulated.model)
        simulated.isAsleep = true
        _ = connection.readAll(for: simulated.model)
        simulated.isAsleep = false

        let awakeAgain = connection.readAll(for: simulated.model)

        XCTAssertEqual(Set(awakeAgain.keys), [.version, .polling, .lighting, .dpi, .buttons, .profiles])
    }

    func testResetOfASilentMouseSendsEveryDefault() throws {
        let x11 = model(slot: 4)
        var changed = try XCTUnwrap(FactoryDefaults.report(.polling, for: x11))
        changed = try XCTUnwrap(Polling(report: changed, scheme: x11.polling)?.writeReport(hertz: 125))
        let simulated = mouse(slot: 4, answers: [], reports: [.polling: changed])

        try simulated.connect().resetEverything(for: x11)

        XCTAssertEqual(simulated.report(.polling), FactoryDefaults.report(.polling, for: x11))
        XCTAssertEqual(simulated.report(.dpi), FactoryDefaults.report(.dpi, for: x11))
    }

    func testProfileSwitchIsStoredAndReadBack() throws {
        let simulated = mouse()
        let connection = simulated.connect()

        _ = try connection.apply(ProfileSettings(current: 3, count: 5))

        XCTAssertEqual(connection.activeProfile(), 3)
    }
}
