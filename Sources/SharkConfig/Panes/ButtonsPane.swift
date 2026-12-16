import SharkKit
import SwiftUI

struct ButtonsPane: View {
    @EnvironmentObject private var model: MouseModel
    let buttons: ButtonSettings?
    let layout: ButtonLayout?

    var body: some View {
        if let buttons, let layout {
            Section {
                ChecksumWarning(isOK: buttons.checksumOK)
                AssumedWarning(keys: [.buttons])
                ForEach(layout.controls) { control in
                    if let binding = buttons.binding(forSlot: control.slot) {
                        ButtonRow(control: control, binding: binding)
                    }
                }
            } header: {
                Text("Assignments")
            } footer: {
                if layout.isReadable || (layout.isInCombinedReport && !model.assumed.contains(.buttons)) {
                    Text("The mouse itself performs these, so they also work on computers without this app. One button always stays Left Click.")
                } else {
                    Text("This model can't report its button assignments. The list shows the factory layout plus the changes made since the mouse was connected, and every change sends the whole list. One button always stays Left Click.")
                }
            }
            .disabled(!model.canWrite)
        } else {
            MissingReport()
        }
    }
}

private struct ButtonRow: View {
    private enum Choice: Hashable {
        case function(ButtonFunction)
        case current
        case newShortcut
        case newMacro
    }

    @EnvironmentObject private var model: MouseModel
    let control: ButtonLayout.Control
    let binding: ButtonBinding
    @State private var isEditingShortcut = false
    @State private var macroDraft: MacroDraft?
    @State private var isReadingMacro = false

    var body: some View {
        Picker(selection: choice) {
            if binding.function == nil {
                Text(binding.name).tag(Choice.current)
                Divider()
            }
            ForEach(ButtonFunction.Group.allCases, id: \.self) { group in
                Section(group.rawValue) {
                    ForEach(ButtonFunction.allCases.filter { $0.group == group }, id: \.self) { function in
                        Text(function.name).tag(Choice.function(function))
                    }
                }
            }
            Divider()
            Text("Keyboard Shortcut…").tag(Choice.newShortcut)
            if model.canHoldMacro(slot: control.slot) {
                Text("Macro…").tag(Choice.newMacro)
            }
        } label: {
            HStack(spacing: 8) {
                Text(control.name)
                if isReadingMacro {
                    ProgressView().controlSize(.small)
                    Text("Reading macro…").foregroundStyle(.secondary)
                }
            }
        }
        .disabled(isReadingMacro)
        .sheet(item: $macroDraft) { draft in
            MacroEditor(draft: draft, format: model.macroFormat) { model.assign($0, toSlot: control.slot) }
        }
        .popover(isPresented: $isEditingShortcut, arrowEdge: .trailing) {
            ShortcutEditor(key: binding.keyboardKey ?? KeyboardKey.all[0], modifiers: binding.keyModifiers) {
                model.assign($0, toSlot: control.slot)
            }
        }
    }

    private var choice: Binding<Choice> {
        Binding(get: { binding.function.map(Choice.function) ?? .current }, set: { new in
            switch new {
            case .function(let function): model.assign(function.binding, toSlot: control.slot)
            case .newShortcut: isEditingShortcut = true
            case .newMacro:
                isReadingMacro = true
                Task {
                    let stored = await model.storedMacro(forSlot: control.slot)
                    isReadingMacro = false
                    macroDraft = MacroDraft(control: control, macro: stored ?? Macro())
                }
            case .current: break
            }
        })
    }
}

private struct ShortcutEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var key: KeyboardKey
    @State var modifiers: KeyModifiers
    let assign: (ButtonBinding) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Keyboard Shortcut").font(.headline)
            HStack(spacing: 6) {
                ForEach(KeyModifiers.all, id: \.name) { item in
                    Toggle(item.name, isOn: Binding(
                        get: { modifiers.contains(item.modifier) },
                        set: { isOn in
                            if isOn { modifiers.insert(item.modifier) } else { modifiers.remove(item.modifier) }
                        }
                    ))
                    .toggleStyle(.button)
                }
            }
            Picker("Key", selection: $key) {
                ForEach(KeyboardKey.all) { Text($0.name).tag($0) }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Assign") {
                    assign(.keyboard(key, modifiers: modifiers))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 330)
    }
}
