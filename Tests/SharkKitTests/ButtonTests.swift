import XCTest
@testable import SharkKit

final class ButtonSettingsTests: XCTestCase {
    func testDecodesACapturedReport() throws {
        let report = Captured.buttons

        let buttons = try XCTUnwrap(ButtonSettings(report: report))

        XCTAssertEqual(buttons.slots.count, 18)
        XCTAssertEqual(buttons.binding(forSlot: 1)?.function, .leftClick)
        XCTAssertEqual(buttons.binding(forSlot: 4)?.function, .dpiCycle)
        XCTAssertEqual(buttons.binding(forSlot: 7)?.function, .forward)
        XCTAssertEqual(buttons.binding(forSlot: 8)?.function, .back)
        XCTAssertEqual(buttons.binding(forSlot: 5)?.isModeKey, true)
        XCTAssertTrue(buttons.checksumOK)
    }

    func testTruncatedReportIsRefused() {
        let report = Array(Captured.buttons.prefix(30))

        let buttons = ButtonSettings(report: report)

        XCTAssertNil(buttons)
    }

    func testR1LayoutNamesOnlySlotsThatHoldAnAction() throws {
        let buttons = try XCTUnwrap(ButtonSettings(report: Captured.buttons))

        let bindings = Captured.layout.controls.compactMap { buttons.binding(forSlot: $0.slot) }

        XCTAssertEqual(bindings.count, 6)
        XCTAssertFalse(bindings.contains { $0.isUnset || $0.isModeKey })
    }
}

final class ButtonBindingTests: XCTestCase {
    func testEveryFunctionHasItsOwnBytes() {
        let functions = ButtonFunction.allCases

        let bindings = Set(functions.map(\.binding))

        XCTAssertEqual(bindings.count, functions.count)
    }

    func testEveryFunctionIsRecognizedFromItsBytes() {
        for function in ButtonFunction.allCases {
            let binding = function.binding

            let recognized = binding.function

            XCTAssertEqual(recognized, function)
        }
    }

    func testNoFunctionUsesTheModeKeyOrKeyboardAction() {
        let bindings = ButtonFunction.allCases.map(\.binding)

        let reserved = bindings.filter { $0.isModeKey || $0.isUnset || $0.action == 0x11 || $0.action == 0x12 }

        XCTAssertTrue(reserved.isEmpty)
    }

    func testKeyboardShortcutStoresModifierBitsAndTheKeyUsage() throws {
        let key = try XCTUnwrap(KeyboardKey(usage: 0x06))

        let binding = ButtonBinding.keyboard(key, modifiers: [.command, .shift])

        XCTAssertEqual(binding, ButtonBinding(action: 0x11, modifiers: 0x0a, key: 0x06))
    }

    func testKeyboardShortcutIsNamedByItsKeys() throws {
        let binding = ButtonBinding(action: 0x11, modifiers: 0x09, key: 0x06)

        let name = binding.name

        XCTAssertEqual(name, "Control + Command + C")
    }

    func testUnknownActionIsNamedByItsCode() {
        let binding = ButtonBinding(action: 0x7f)

        let name = binding.name

        XCTAssertEqual(name, "Unknown Action 0x7F")
    }

    func testKeyboardKeysHaveUniqueUsages() {
        let keys = KeyboardKey.all

        let usages = Set(keys.map(\.usage))

        XCTAssertEqual(usages.count, keys.count)
    }
}

final class ButtonAssignmentTests: XCTestCase {
    private func assign(_ binding: ButtonBinding, toSlot slot: Int, in report: [UInt8] = Captured.buttons)
        -> Result<[UInt8], ButtonSettings.ChangeError> {
        ButtonSettings.writeReport(basedOn: report, assigning: binding, toSlot: slot, layout: Captured.layout)
    }

    func testAssigningChangesOnlyThatSlotAndTheChecksum() throws {
        let original = Captured.buttons

        let report = try assign(ButtonFunction.mute.binding, toSlot: 8).get()

        let changed = report.indices.filter { report[$0] != original[$0] }
        XCTAssertEqual(changed, [24, 58])
        XCTAssertEqual(report[24], 0x1a)
        XCTAssertTrue(Checksum.matches(report, at: 57))
    }

    func testAssigningAKeyboardShortcutWritesAllThreeBytes() throws {
        let key = try XCTUnwrap(KeyboardKey(usage: 0x19))

        let report = try assign(.keyboard(key, modifiers: .command), toSlot: 7).get()

        XCTAssertEqual(Array(report[21...23]), [0x11, 0x08, 0x19])
    }

    func testRemovingTheOnlyLeftClickIsRefused() {
        let binding = ButtonFunction.rightClick.binding

        let result = assign(binding, toSlot: 1)

        XCTAssertEqual(result, .failure(.wouldRemoveLastLeftClick))
    }

    func testLeftClickCanMoveOnceAnotherButtonHasIt() throws {
        let leftClick = ButtonFunction.leftClick.binding
        let withTwo = try assign(leftClick, toSlot: 2).get()

        let result = assign(ButtonFunction.rightClick.binding, toSlot: 1, in: withTwo)

        XCTAssertNoThrow(try result.get())
    }

    func testTheModeKeySlotCannotBeReassigned() {
        let binding = ButtonFunction.back.binding

        let result = assign(binding, toSlot: 5)

        XCTAssertEqual(result, .failure(.slotNotAssignable))
    }

    func testTheModeKeyCannotBeGivenToAnotherButton() {
        let binding = ButtonBinding(action: 0x3c)

        let result = assign(binding, toSlot: 8)

        XCTAssertEqual(result, .failure(.slotNotAssignable))
    }

    func testSlotsOutsideTheLayoutAreRefused() {
        let binding = ButtonFunction.back.binding

        let result = assign(binding, toSlot: 17)

        XCTAssertEqual(result, .failure(.slotNotAssignable))
    }

    func testAnotherReportIsRefused() {
        let binding = ButtonFunction.back.binding

        let result = assign(binding, toSlot: 8, in: Captured.dpi)

        XCTAssertEqual(result, .failure(.notAButtonReport))
    }
}
