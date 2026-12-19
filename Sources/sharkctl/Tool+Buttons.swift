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
        printRow("Sending", hexString(original))
        _ = try mouse.apply(original, as: .buttons, profile: profile, readingBack: false)
        printRow("Status", "accepted")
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
        reports.forEach { printRow("Report", hexString($0)) }
        guard !reports.isEmpty, let macro = format.macro(from: reports) else { return printRow("Macro", "none") }
        describe(macro)
    }

    func setMacro(_ macro: Macro, slot: Int) throws {
        let format = model.macroFormat
        guard let reports = format.reports(for: macro, number: try macroNumber(forSlot: slot)) else {
            throw ToolError.invalid("macro: it is empty or too long")
        }
        reports.forEach { printRow("Sending", hexString($0)) }
        let start = Date()
        try mouse.apply(macro: reports, format: format)
        printRow("Status", "stored, \(mouse.verdict(on: ReadSpec.macro.id, since: start))")
    }

    private func macroNumber(forSlot slot: Int) throws -> Int {
        guard let number = model.buttonLayout.macroNumber(forSlot: slot) else {
            throw ToolError.invalid("button slot for a macro; see \"read\" for slots")
        }
        return number
    }

    private func describe(_ macro: Macro) {
        switch macro.playback {
        case .times(let count): printRow("Playback", "\(count) time\(count == 1 ? "" : "s")")
        case .untilAnyButton: printRow("Playback", "until a button is pressed")
        case .whileHeld: printRow("Playback", "while the button is held")
        }
        printHeader("Steps")
        for (index, step) in macro.steps.enumerated() {
            let number = String(index + 1)
            if case .move(let dx, let dy) = step.input {
                printEntry(number, "move", "\(dx) \(dy)", "\(step.delay) ms")
            } else {
                printEntry(number, step.isPress ? "press" : "release", step.input.name, "\(step.delay) ms")
            }
        }
    }
}
