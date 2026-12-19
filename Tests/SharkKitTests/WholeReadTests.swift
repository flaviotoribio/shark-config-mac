import XCTest
@testable import SharkKit

final class WholeReadTests: XCTestCase {
    private func mouse(answers: Set<ReportKey>) -> SimulatedMouse {
        var behavior = SimulatedMouse.Behavior(answers: answers)
        behavior.timeScale = 0
        return SimulatedMouse(model: Captured.model, behavior: behavior, reports: Sample.reports)
    }

    func testEveryProfileIsReadForABackup() throws {
        let connection = mouse(answers: SimulatedMouse.everyReport).connect()

        let contents = try connection.readForBackup(for: Captured.model)

        XCTAssertEqual(contents.profiles.count, ProfileSettings.maximumCount)
        XCTAssertEqual(Set(contents.profiles.values.map { Set($0.keys) }).count, 1)
    }

    func testMouseThatReturnsNothingGivesNoBackup() {
        let connection = mouse(answers: []).connect()

        XCTAssertThrowsError(try connection.readForBackup(for: Captured.model)) { error in
            guard case MouseError.incompleteRead = error else { return XCTFail("\(error)") }
        }
    }
}
