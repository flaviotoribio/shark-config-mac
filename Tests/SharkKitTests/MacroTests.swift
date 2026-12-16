import XCTest
@testable import SharkKit

final class MacroTests: XCTestCase {
    private let a = Macro.Input.key(KeyboardKey(usage: 0x04)!)
    private let b = Macro.Input.key(KeyboardKey(usage: 0x05)!)
    private let standard = MacroFormat.standard
    private let chained = MacroFormat.format(forSlot: 11)

    /// Read back from a real R1 after storing "tap A, tap B with long waits, twice"
    private var captured: [UInt8] {
        var report = [UInt8](repeating: 0, count: 0x83)
        report.replaceSubrange(0..<3, with: [0x09, 0x83, 0x08])
        report[7] = 0x02
        report.replaceSubrange(28..<41, with: [0x06, 0x05, 0x04, 0x85, 0x04, 0x0a, 0x05, 0x07, 0x03, 0x8a, 0x05, 0x07, 0x03])
        report.replaceSubrange(129..<131, with: [0x4c, 0x01])
        return report
    }

    private var tapAThenB: Macro {
        Macro(playback: .times(2), steps: [
            Macro.Step(input: a, isPress: true, delay: 50),
            Macro.Step(input: a, isPress: false, delay: 50),
            Macro.Step(input: b, isPress: true, delay: 1500),
            Macro.Step(input: b, isPress: false, delay: 1500),
        ])
    }

    private func taps(_ count: Int, delay: Int = 20) -> Macro {
        Macro(steps: (0..<count).map { Macro.Step(input: a, isPress: $0 % 2 == 0, delay: delay) })
    }

    func testDecodesAMacroReadFromAMouse() throws {
        let report = captured

        let macro = try XCTUnwrap(standard.macro(from: [report]))

        XCTAssertEqual(macro, tapAThenB)
    }

    func testEncodesTheSettingsTheMouseStored() throws {
        let macro = tapAThenB

        let reports = try XCTUnwrap(standard.reports(for: macro, number: 8))

        XCTAssertEqual(reports.count, 1)
        XCTAssertEqual(Array(reports[0][..<129]), Array(captured[..<129]))
        XCTAssertTrue(standard.isStored(reports[0], in: captured))
    }

    func testChecksumIsWrittenHighByteFirst() throws {
        let report = try XCTUnwrap(standard.reports(for: tapAThenB, number: 8)).first!

        let checksum = Array(report[129...])

        XCTAssertEqual(checksum, [0x01, 0x4c])
    }

    func testShortWaitTakesTwoBytesAndLongWaitFour() {
        let short = Macro.Step(input: a, isPress: false, delay: 1270)
        let long = Macro.Step(input: a, isPress: true, delay: 1280)

        let bytes = (standard.encode(short).bytes, standard.encode(long).bytes)

        XCTAssertEqual(bytes.0, [0xff, 0x04])
        XCTAssertEqual(bytes.1, [0x08, 0x04, 0x06, 0x03])
    }

    func testWaitsAreKeptWithinWhatTheMouseStores() {
        let format = standard

        let stored = (format.storedWait(0), format.storedWait(90_000), format.storedWait(1234))

        XCTAssertEqual(stored.0, 10)
        XCTAssertEqual(stored.1, 50_000)
        XCTAssertEqual(stored.2, 1230)
    }

    func testMillisecondModelsKeepSingleMilliseconds() {
        let plain = MacroFormat.format(forSlot: 6)
        let odd = MacroFormat.format(forSlot: 5)

        let stored = (plain.storedWait(37), plain.storedWait(1500), odd.storedWait(36), odd.storedWait(0))

        XCTAssertEqual(stored.0, 37)
        XCTAssertEqual(stored.1, 1501)
        XCTAssertEqual(stored.2, 37)
        XCTAssertEqual(stored.3, 3)
    }

    func testEmptyAndOverlongMacrosAreRefused() {
        let empty = Macro()
        let overlong = taps(51)

        let reports = (standard.reports(for: empty, number: 1), standard.reports(for: overlong, number: 1))

        XCTAssertNil(reports.0)
        XCTAssertNil(reports.1)
    }

    func testPointerMovesAreOnlyStoredWhereTheModelHasThem() {
        let macro = Macro(steps: [Macro.Step(input: .move(dx: 5, dy: -5), isPress: true, delay: 20)])

        let reports = (standard.reports(for: macro, number: 1), chained.reports(for: macro, number: 1))

        XCTAssertNil(reports.0)
        XCTAssertEqual(reports.1?.first.map { Array($0[28..<35]) }, [3, 20, 0xf6, 0x00, 0x05, 0xff, 0xfb])
    }

    func testErasedMacroSlotHoldsNoMacro() {
        let erased = [0x09, 0x83, 0x08] + [UInt8](repeating: 0xff, count: 128)

        let macro = standard.macro(from: [erased])

        XCTAssertNil(macro)
    }

    func testLongMacroContinuesInTheNextNumber() throws {
        let macro = taps(60)

        let reports = try XCTUnwrap(chained.reports(for: macro, number: 13))

        XCTAssertEqual(reports.map { $0[2] }, [13, 14])
        XCTAssertEqual(Array(reports[0][(29 + 98)..<(29 + 100)]), [14, 0xfe])
        XCTAssertEqual(reports[0][28], 50)
        XCTAssertEqual(reports[1][28], 11)
        XCTAssertEqual(reports[1][3...7], [0, 0, 0, 0, 0])
    }

    func testChainedMacroRoundTrips() throws {
        var macro = taps(150, delay: 21)
        macro.steps.insert(Macro.Step(input: .move(dx: -300, dy: 400), isPress: true, delay: 310), at: 70)
        macro.playback = .whileHeld

        let reports = try XCTUnwrap(chained.reports(for: macro, number: 1))
        let decoded = chained.macro(from: reports)

        XCTAssertEqual(reports.count, 4)
        XCTAssertEqual(decoded, macro)
    }

    func testChainStopsAtFourParts() {
        let macro = taps(197)

        let reports = chained.reports(for: macro, number: 1)

        XCTAssertNil(reports)
    }

    func testReportIsSentAsPagesOfSixtyBytes() throws {
        let report = try XCTUnwrap(standard.reports(for: tapAThenB, number: 8)).first!
        let short = MacroFormat.format(forSlot: 7)
        let shortReport = try XCTUnwrap(short.reports(for: tapAThenB, number: 1)).first!

        let pages = standard.pages(of: report, throughReceiver: false)
        let shortPages = short.pages(of: shortReport, throughReceiver: false)

        XCTAssertEqual(pages.map(\.count), [64, 64, 64])
        XCTAssertEqual(pages.map { Array($0[..<4]) }, [[0x09, 0x40, 0x08, 0], [0x09, 0x40, 0x08, 1], [0x09, 0x40, 0x08, 2]])
        XCTAssertEqual(Array(pages[0][4...]), Array(report[3..<63]))
        XCTAssertEqual(Array(pages[2][4..<12]), Array(report[123...]))
        XCTAssertEqual(shortPages.map(\.count), [64, 64])
        XCTAssertEqual(Array(shortPages[1][4..<52]), Array(shortReport[63...]))
    }

    func testLastPageIsDeclaredShorterThroughTheReceiver() throws {
        let report = try XCTUnwrap(standard.reports(for: tapAThenB, number: 8)).first!

        let pages = standard.pages(of: report, throughReceiver: true)

        XCTAssertEqual(pages.map { $0[1] }, [0x40, 0x40, 0x0c])
    }

    func testShortReportGetsAnEmptyThirdPageThroughTheReceiver() throws {
        let short = MacroFormat.format(forSlot: 7)
        let report = try XCTUnwrap(short.reports(for: tapAThenB, number: 5)).first!

        let pages = short.pages(of: report, throughReceiver: true)

        XCTAssertEqual(pages.map { Array($0[..<4]) }, [[0x09, 0x40, 0x05, 0], [0x09, 0x40, 0x05, 1], [0x09, 0x0c, 0x05, 2]])
        XCTAssertEqual(Array(pages[1][4..<52]), Array(report[63...]))
        XCTAssertEqual(Array(pages[2][4...]), [UInt8](repeating: 0, count: 60))
    }

    func testTwoModelsStoreAtMostTenLongWaits() {
        let capped = [1, 2].map(MacroFormat.format(forSlot:))
        let uncapped = standard
        let step = Macro.Step(input: a, isPress: true, delay: 2000)
        let (ten, eleven) = (Macro(steps: Array(repeating: step, count: 10)), Macro(steps: Array(repeating: step, count: 11)))

        let fits = capped.map { [$0.fits(ten), $0.fits(eleven)] }

        XCTAssertEqual(fits, [[true, false], [true, false]])
        XCTAssertTrue(uncapped.fits(eleven))
    }

    func testRoundWaitsGetTheSmallestRemainderEachModelStores() {
        let formats = [7, 8, 13].map(MacroFormat.format(forSlot:))

        let stored = formats.map { $0.storedWait(200) }

        XCTAssertEqual(stored, [202, 202, 201])
    }

    func testAButtonCanOnlyPlayItsOwnMacro() throws {
        let own = ButtonBinding.macro(number: 8)
        let other = ButtonBinding.macro(number: 7)

        let results = [own, other].map {
            ButtonSettings.writeReport(basedOn: Captured.buttons, assigning: $0, toSlot: 8, layout: Captured.layout)
        }

        XCTAssertEqual(try results[0].get()[24..<27], [0x12, 0x00, 0x08])
        XCTAssertEqual(results[1], .failure(.slotNotAssignable))
    }

    func testMacroNumbersFollowEachModelsTable() {
        let models = [3, 10, 11, 16, 7].map(model(slot:))

        let numbers = models.map(\.buttonLayout.macroNumbers)

        XCTAssertEqual(numbers[0], [1: 1, 2: 2, 3: 3, 4: 4, 7: 7, 8: 8])
        XCTAssertEqual(numbers[1], [1: 1, 2: 5, 3: 9, 7: 13, 8: 17])
        XCTAssertEqual(numbers[2], [1: 1, 2: 5, 3: 9, 5: 13, 6: 17])
        XCTAssertEqual(numbers[3], [1: 1, 2: 5, 3: 9, 4: 13, 5: 17])
        XCTAssertEqual(numbers[4], [1: 1, 2: 5, 3: 9, 5: 13, 6: 17])
    }
}

/// Macro reports as each family of models expects them, for comparison with what the library builds
final class ReferenceMacroTests: XCTestCase {
    private struct Vectors: Decodable {
        struct Case: Decodable {
            let slot, number, playback: Int
            let `repeat`: Int
            let steps: [[Int]]
            let reports: [String]

            var format: MacroFormat { model(slot: slot).macroFormat }

            private var playbackMode: Macro.Playback {
                switch playback {
                case 1: .untilAnyButton
                case 2: .whileHeld
                default: .times(`repeat`)
                }
            }

            private func step(from values: [Int]) -> Macro.Step {
                let kind = values[0]
                let isMove = kind == 0
                let input = isMove ? Macro.Input.move(dx: values[3], dy: values[4]) : Macro.Input(code: UInt8(values[1]))!
                return Macro.Step(input: input, isPress: kind != 2, delay: values[2])
            }

            var macro: Macro {
                Macro(playback: playbackMode, steps: steps.map(step))
            }

            /// Waits rounded the way the model stores them
            var macroAsStored: Macro {
                var stored = macro
                for index in stored.steps.indices {
                    stored.steps[index].delay = format.storedWait(stored.steps[index].delay)
                }
                return stored
            }
        }
        let cases: [Case]
    }

    private static func bytes(_ hex: String) -> [UInt8] {
        stride(from: 0, to: hex.count, by: 2).map { offset in
            let start = hex.index(hex.startIndex, offsetBy: offset)
            return UInt8(hex[start..<hex.index(start, offsetBy: 2)], radix: 16)!
        }
    }

    private func load() throws -> [Vectors.Case] {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "reference-macros", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url)).cases
    }

    func testEveryFamilyBuildsTheReferenceReports() throws {
        let cases = try load()

        let built = cases.map { $0.format.reports(for: $0.macro, number: $0.number) }

        XCTAssertEqual(Set(cases.map(\.slot)), [3, 5, 6, 7, 10, 11])
        for (index, (reference, reports)) in zip(cases, built).enumerated() {
            XCTAssertEqual(
                reports?.map(hexString).map { $0.replacingOccurrences(of: " ", with: "") },
                reference.reports,
                "case \(index), model \(reference.slot)"
            )
        }
    }

    func testReferenceReportsDecodeToWhatTheMouseWillPlay() throws {
        let cases = try load()

        let decoded = cases.map { $0.format.macro(from: $0.reports.map(Self.bytes)) }

        for (reference, macro) in zip(cases, decoded) {
            XCTAssertEqual(macro, reference.macroAsStored, "model \(reference.slot)")
        }
    }
}
