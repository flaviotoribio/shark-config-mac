import XCTest
@testable import sharkctl

final class OutputTests: XCTestCase {
    func testRowSplitsAtItsFirstColon() {
        let line = Output.row("Polling rate", "1000 Hz")

        let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }

        XCTAssertEqual(parts, ["Polling rate", "1000 Hz"])
    }

    func testListIsAHeaderThenIndentedEntriesWithTheirFields() {
        let lines = [Output.header("DPI stages"), Output.entry("2", ["1600", "#00FF00", "selected"])]

        let fields = lines[1].dropFirst(2).split(separator: ":", maxSplits: 1)[1].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }

        XCTAssertEqual(lines[0], "DPI stages:")
        XCTAssertTrue(lines[1].hasPrefix("  2: "))
        XCTAssertEqual(fields, ["1600", "#00FF00", "selected"])
    }
}
