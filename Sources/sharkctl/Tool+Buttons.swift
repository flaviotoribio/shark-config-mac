import Foundation
import SharkKit

extension Tool {
    func setButton(slot: Int, to word: String) throws {
        let layout = model.buttonLayout
        let binding = try binding(named: word, forSlot: slot)
        let original = buttonReport
        switch ButtonSettings.writeReport(basedOn: original, assigning: binding, toSlot: slot, layout: layout) {
        case .success(let new):
            try apply(new, replacing: original, as: .buttons)
        case .failure(.wouldRemoveLastLeftClick):
            throw ToolError.invalid("a layout with no Left Click button")
        case .failure:
            let slots = layout.controls.map { String($0.slot) }.joined(separator: ", ")
            throw ToolError.invalid("slot \(slot); assignable slots are \(slots)")
        }
    }

    /// Sends the button report back unchanged and waits for the mouse to accept it
    func rewriteButtons() throws {
        let original = buttonReport
        print("sending \(hexString(original))")
        _ = try mouse.apply(original, as: .buttons, profile: profile, readingBack: false)
        print("accepted by the mouse")
    }

    private func binding(named word: String, forSlot slot: Int) throws -> ButtonBinding {
        if word == "macro", let number = model.buttonLayout.macroNumber(forSlot: slot) {
            return .macro(number: number)
        }
        if let function = ButtonFunction.allCases.first(where: { keyword(for: $0) == word }) {
            return function.binding
        }
        let list = ButtonFunction.allCases.map(keyword).joined(separator: ", ")
        throw ToolError.invalid("\(word); functions are macro, \(list)")
    }

    /// A function's name as typed on the command line: lowercase letters only
    private func keyword(for function: ButtonFunction) -> String {
        function.name.lowercased().filter(\.isLetter)
    }
}

// MARK: - Macros

extension Tool {
    func showMacro(slot: Int) throws {
        let format = model.macroFormat
        guard format.isReadable else {
            throw ToolError.invalid("command: this model does not return stored macros")
        }
        let reports = try mouse.readMacro(number: try macroNumber(forSlot: slot), format: format)
        reports.forEach { print(hexString($0)) }
        guard !reports.isEmpty, let macro = format.macro(from: reports) else { return print("No macro stored.") }
        describe(macro)
    }

    func setMacro(_ macro: Macro, slot: Int) throws {
        let format = model.macroFormat
        guard let reports = format.reports(for: macro, number: try macroNumber(forSlot: slot)) else {
            throw ToolError.invalid("macro: it is empty or too long")
        }
        reports.forEach { print("sending \(hexString($0))") }
        let start = Date()
        try mouse.apply(macro: reports, format: format)
        print("stored; status reply: \(mouse.verdict(on: ReadSpec.macro.id, since: start))")
    }

    private func macroNumber(forSlot slot: Int) throws -> Int {
        guard let number = model.buttonLayout.macroNumber(forSlot: slot) else {
            throw ToolError.invalid("button slot for a macro; see \"read\" for slots")
        }
        return number
    }

    private func describe(_ macro: Macro) {
        switch macro.playback {
        case .times(let count): print("Plays \(count) time\(count == 1 ? "" : "s")")
        case .untilAnyButton: print("Repeats until a button is pressed")
        case .whileHeld: print("Repeats while the button is held")
        }
        for step in macro.steps {
            if case .move(let dx, let dy) = step.input {
                print("  move    \(dx), \(dy), \(step.delay) ms")
            } else {
                print("  \(step.isPress ? "press  " : "release") \(step.input.name), \(step.delay) ms")
            }
        }
    }
}
