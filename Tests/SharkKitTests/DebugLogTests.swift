import XCTest
@testable import SharkKit

final class DebugLogTests: XCTestCase {
    private let log = DebugLog.shared

    override func tearDown() {
        log.isEnabled = false
    }

    private func mouse(answers: Set<ReportKey>) -> SimulatedMouse {
        var behavior = SimulatedMouse.Behavior(answers: answers)
        behavior.timeScale = 0
        return SimulatedMouse(model: Captured.model, behavior: behavior, reports: Sample.reports)
    }

    func testNothingIsKeptWhileSwitchedOff() {
        log.isEnabled = true
        log.isEnabled = false

        log.note("ignored")
        _ = mouse(answers: SimulatedMouse.everyReport).connect().readReport(.polling)

        XCTAssertFalse(log.text.contains("ignored"))
        XCTAssertFalse(log.text.contains("SET"))
    }

    func testReadIsLoggedAsRequestHandshakeAndAnswer() {
        let connection = mouse(answers: SimulatedMouse.everyReport).connect()
        log.isEnabled = true

        _ = connection.readReport(.polling)

        let lines = log.text.split(separator: "\n").map { String($0.dropFirst(11)) }
        XCTAssertEqual(lines, [
            "[fa61] SET a0 06 09 00 01 00 00 00",
            "[fa61] GET a0 01 00 00 00 00 00 00",
            "[fa61] GET 06 09 01 01 fe 00 00 00 00",
        ])
    }

    func testUnansweredReadAndStatusReplyAreNamed() throws {
        let simulated = mouse(answers: [])
        let connection = simulated.connect()
        let report = try XCTUnwrap(simulated.report(.polling))
        log.isEnabled = true

        _ = connection.readReport(.dpi)
        _ = try connection.apply(report, as: .polling)

        XCTAssertTrue(log.text.contains("[fa61] no usable answer for dpi (report 04, profile 1)"))
        XCTAssertTrue(log.text.contains("[fa61] SET 06 09 01 01 fe 00 00 00 00"))
        XCTAssertTrue(log.text.contains("[fa61] status reply for report 06: accepted"))
    }

    func testOnlyAChangedBatteryReportIsLogged() {
        let connection = mouse(answers: []).connect()
        log.isEnabled = true

        for level: UInt8 in [8, 8, 8, 7] { connection.logInput([0x10, 0x40, 0x01, level]) }
        connection.logInput([0x10, 0x10, 0x02, 0x00])
        connection.logInput([0x10, 0x10, 0x02, 0x00])

        XCTAssertEqual(log.text.components(separatedBy: "EVT 10 40").count - 1, 2)
        XCTAssertEqual(log.text.components(separatedBy: "EVT 10 10").count - 1, 2)
    }

    func testSwitchingOnStartsAnEmptyLogAndLongLogsDropTheirStart() {
        log.isEnabled = true
        log.note("first")
        log.isEnabled = false
        log.isEnabled = true

        for number in 0...DebugLog.lineLimit { log.note("line \(number)") }

        XCTAssertFalse(log.text.contains("first"))
        XCTAssertTrue(log.text.hasPrefix("(1000 earlier lines dropped)"))
        XCTAssertTrue(log.text.contains("line \(DebugLog.lineLimit)\n"))
    }

    func testMultilineNoteKeepsItsLinesTogether() {
        log.isEnabled = true

        log.note("header\ndetail")

        XCTAssertTrue(log.text.hasSuffix("header\n           detail\n"))
    }
}
