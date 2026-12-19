import SharkKit
import XCTest
@testable import sharkctl

final class InvocationTests: XCTestCase {
    private func command(_ line: String) throws -> Command {
        try Invocation(arguments: line.split(separator: " ").map(String.init)).command
    }

    func testOnlyWhatBluetoothCarriesIsRunOverIt() throws {
        let carried = ["read", "raw", "dpi 1 800", "backup file.json"]
        let notCarried = ["polling 1000", "profile 2", "restore file.json", "reset", "reconnect"]

        let needsCable = try (carried + notCarried).map { try command($0).needsCableOrDongle }

        XCTAssertEqual(needsCable, [false, false, false, false, true, true, true, true, true])
    }

    func testNoArgumentsReadsTheSettings() throws {
        let arguments: [String] = []

        let invocation = try Invocation(arguments: arguments)

        XCTAssertEqual(invocation.command, .read)
        XCTAssertNil(invocation.profile)
    }

    func testProfileOptionIsTakenFromAnywhereOnTheLine() throws {
        let before = ["--profile", "3", "dpi", "1", "800"]
        let after = ["dpi", "1", "800", "--profile", "3"]

        let invocations = try [before, after].map(Invocation.init(arguments:))

        XCTAssertEqual(invocations.map(\.profile), [3, 3])
        XCTAssertEqual(invocations.map(\.command), [.dpi(stage: 1, dpi: 800), .dpi(stage: 1, dpi: 800)])
    }

    func testModelOptionIsTakenInLowercase() throws {
        let line = ["polling", "500", "--model", "X6"]

        let invocation = try Invocation(arguments: line)

        XCTAssertEqual(invocation.model, "x6")
        XCTAssertEqual(invocation.command, .polling(hertz: 500, forReceiver: false))
    }

    func testMouseOptionIsTakenWithTheListCommandApart() throws {
        let lines = [["--mouse", "A3F9C2", "battery"], ["list"]]

        let invocations = try lines.map(Invocation.init(arguments:))

        XCTAssertEqual(invocations.map(\.mouse), ["a3f9c2", nil])
        XCTAssertEqual(invocations.map(\.command), [.battery, .list])
    }

    func testMouseIsChosenByNumberOrID() {
        let ids = ["a3f9c2", "000002", "77b1e0"]

        let chosen = ["1", "3", "77b1e0", "000002"].map { Device.index(of: $0, among: ids) }

        XCTAssertEqual(chosen, [0, 2, 2, 1])
    }

    func testChoiceThatNamesNoSingleMouseIsRefused() {
        let ids = ["a3f9c2", "a3f9c2", "77b1e0"]

        let chosen = ["0", "4", "ffffff", "a3f9c2"].map { Device.index(of: $0, among: ids) }

        XCTAssertEqual(chosen, [nil, nil, nil, nil])
    }

    func testModelOptionNeedsAName() {
        let line = ["read", "--model"]

        let error = thrownError { try Invocation(arguments: line) }

        XCTAssertTrue(error is UsageError)
    }

    func testModelsThatShareIdentifiersHaveDistinctKeywords() {
        let candidates = KnownModel.with(id: 0x10)!.candidates

        let keywords = candidates.map(Device.keyword)

        XCTAssertEqual(keywords, ["r1", "x6", "x3"])
    }

    func testProfileOptionNeedsANumber() {
        let lines = ["--profile", "--profile two read"]

        let errors = lines.map { line in thrownError { try self.command(line) } }

        XCTAssertTrue(errors.allSatisfy { $0 is UsageError })
    }

    func testEachCommandIsRecognized() throws {
        let expected: [String: Command] = [
            "help": .help,
            "--help": .help,
            "version": .version,
            "--version": .version,
            "read": .read,
            "raw": .raw,
            "battery": .battery,
            "reconnect": .reconnect,
            "polling 500": .polling(hertz: 500, forReceiver: false),
            "polling receiver 4000": .polling(hertz: 4000, forReceiver: true),
            "dpi 2 1600": .dpi(stage: 2, dpi: 1600),
            "dpi rewrite": .dpiRewrite,
            "power 1 10 4": .power(sleepSteps: 1, deepSleepMinutes: 10, debounceSteps: 4),
            "sensor on off": .sensor(angleSnap: true, rippleControl: false),
            "button 7 forward": .button(slot: 7, function: "forward"),
            "button rewrite": .buttonRewrite,
            "profile 2": .profile(2),
            "backup mouse.json": .backup(path: "mouse.json"),
            "restore mouse.json": .restore(path: "mouse.json"),
            "reset": .reset,
            "reset all": .resetAll,
            "macro 8": .macro(slot: 8),
        ]

        let parsed = try expected.keys.reduce(into: [String: Command]()) { $0[$1] = try command($1) }

        XCTAssertEqual(parsed, expected)
    }

    func testMalformedLinesAreUsageErrors() {
        let lines = [
            "fly",
            "read now",
            "polling",
            "polling fast",
            "polling dongle 500",
            "dpi 1",
            "dpi one 800",
            "power 1 10",
            "sensor on maybe",
            "button 7",
            "profile",
            "backup",
            "reset some",
            "macro",
            "macro-set 8 1",
            "macro-set 8 often a",
            "macro-set 8 1 a:soon",
        ]

        let errors = lines.map { line in thrownError { try self.command(line) } }

        XCTAssertTrue(errors.allSatisfy { $0 is UsageError })
    }

    func testMacroKeysBecomeAPressAndAReleaseEach() throws {
        let line = "macro-set 8 2 a b:120"

        let parsed = try command(line)

        guard case .macroSet(let slot, let macro) = parsed else { return XCTFail("not a macro command") }
        XCTAssertEqual(slot, 8)
        XCTAssertEqual(macro.playback, .times(2))
        XCTAssertEqual(macro.steps.map(\.input.name), ["A", "A", "B", "B"])
        XCTAssertEqual(macro.steps.map(\.isPress), [true, false, true, false])
        XCTAssertEqual(macro.steps.map(\.delay), [50, 50, 120, 120])
    }

    func testMacroPlaybackWords() throws {
        let lines = ["macro-set 8 hold a", "macro-set 8 toggle a"]

        let playbacks = try lines.map(command).map { parsed -> Macro.Playback? in
            guard case .macroSet(_, let macro) = parsed else { return nil }
            return macro.playback
        }

        XCTAssertEqual(playbacks, [.whileHeld, .untilAnyButton])
    }

    func testUnknownMacroKeyIsNamed() {
        let line = "macro-set 8 1 notakey"

        let error = thrownError { try self.command(line) }

        XCTAssertEqual(error?.localizedDescription, "Not a valid value: key notakey.")
    }
}

private func thrownError<T>(_ call: () throws -> T) -> Error? {
    do {
        _ = try call()
        return nil
    } catch {
        return error
    }
}
