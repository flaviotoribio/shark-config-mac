import SharkKit
import SwiftUI

struct MacroDraft: Identifiable {
    let id = UUID()
    let control: ButtonLayout.Control
    var macro: Macro
}

struct MacroEditor: View {
    private enum Playback: Hashable {
        case times, whileHeld, untilAnyButton
    }

    private struct Row: Identifiable {
        let id = UUID()
        var step: Macro.Step
    }

    @Environment(\.dismiss) private var dismiss
    let control: ButtonLayout.Control
    let format: MacroFormat
    let save: (Macro) -> Void
    @State private var playback: Playback
    @State private var repeatCount: Int
    @State private var rows: [Row]
    @State private var draggedRow: UUID?
    @State private var dropTarget: UUID?

    private static let inputs = Macro.MouseButton.allCases.map(Macro.Input.mouse) + KeyboardKey.all.map(Macro.Input.key)
    private static let defaultDelay = 50
    private static let defaultMove = Macro.Input.move(dx: 10, dy: 0)

    init(draft: MacroDraft, format: MacroFormat, save: @escaping (Macro) -> Void) {
        control = draft.control
        self.format = format
        self.save = save
        switch draft.macro.playback {
        case .times(let count):
            _playback = State(initialValue: .times)
            _repeatCount = State(initialValue: count)
        case .whileHeld:
            _playback = State(initialValue: .whileHeld)
            _repeatCount = State(initialValue: 1)
        case .untilAnyButton:
            _playback = State(initialValue: .untilAnyButton)
            _repeatCount = State(initialValue: 1)
        }
        _rows = State(initialValue: draft.macro.steps.map { Row(step: $0) })
    }

    private var macro: Macro {
        let mode: Macro.Playback = switch playback {
        case .times: .times(repeatCount)
        case .whileHeld: .whileHeld
        case .untilAnyButton: .untilAnyButton
        }
        return Macro(playback: mode, steps: rows.map(\.step))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Macro for \(control.name)").font(.headline)

            HStack {
                Picker("Play", selection: $playback) {
                    Text("A set number of times").tag(Playback.times)
                    Text("While the button is held").tag(Playback.whileHeld)
                    Text("Until any button is pressed").tag(Playback.untilAnyButton)
                }
                .fixedSize()
                if playback == .times {
                    Stepper("\(repeatCount)×", value: $repeatCount, in: 1...255)
                }
            }

            // Not a List: its rows hold back the first click on a text field
            ScrollView {
                VStack(spacing: 6) {
                ForEach($rows) { $row in
                    HStack {
                        Image(systemName: "line.3.horizontal")
                            .foregroundStyle(.tertiary)
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                            .help("Drag to reorder")
                            .onDrag {
                                draggedRow = row.id
                                return NSItemProvider(object: row.id.uuidString as NSString)
                            }
                        if case .move(let dx, let dy) = row.step.input {
                            Text("Move")
                                .frame(width: 95, alignment: .leading)
                            TextField(
                                "Right",
                                value: Binding(get: { dx }, set: { row.step.input = .move(dx: $0, dy: dy) }),
                                format: .number
                            )
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 58)
                            Text("right,").foregroundStyle(.secondary)
                            TextField(
                                "Down",
                                value: Binding(get: { dy }, set: { row.step.input = .move(dx: dx, dy: $0) }),
                                format: .number
                            )
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 58)
                            Text("down").foregroundStyle(.secondary)
                        } else {
                            Picker("Action", selection: $row.step.isPress) {
                                Text("Press").tag(true)
                                Text("Release").tag(false)
                            }
                            .frame(width: 95)
                            Picker("Key or button", selection: $row.step.input) {
                                ForEach(Self.inputs, id: \.self) { Text($0.name).tag($0) }
                            }
                        }
                        Spacer()
                        Text("then wait")
                            .foregroundStyle(.secondary)
                        TextField("Delay", value: $row.step.delay, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 70)
                            .multilineTextAlignment(.trailing)
                        Text("ms")
                            .foregroundStyle(.secondary)
                        Button { rows.removeAll { $0.id == row.id } } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove step")
                    }
                    .labelsHidden()
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(
                        row.id == draggedRow ? Color.accentColor.opacity(0.3) : .clear,
                        in: RoundedRectangle(cornerRadius: 6)
                    )
                    .overlay(alignment: landsAfter(row.id) ? .bottom : .top) {
                        if row.id == dropTarget, row.id != draggedRow {
                            Capsule().fill(Color.accentColor).frame(height: 2).offset(y: landsAfter(row.id) ? 4 : -4)
                        }
                    }
                    .dropDestination(for: String.self) { dragged, _ in
                        draggedRow = nil
                        return move(rowWithID: dragged.first, onto: row.id)
                    } isTargeted: { isTargeted in
                        if isTargeted { dropTarget = row.id } else if dropTarget == row.id { dropTarget = nil }
                    }
                }
                }
                .padding(4)
            }
            // Hover is only reported when no drag is under way, so this clears a drag that was let go elsewhere
            .onContinuousHover { _ in if draggedRow != nil { draggedRow = nil } }
            .frame(height: 260)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                if rows.isEmpty {
                    Text("Add a key or a click to start.").foregroundStyle(.secondary)
                }
            }

            HStack {
                Button("Add Key Tap") { addTap(.key(KeyboardKey.all[0])) }
                Button("Add Click") { addTap(.mouse(.left)) }
                if format.storesPointerMoves {
                    Button("Add Move") {
                        rows.append(Row(step: Macro.Step(input: Self.defaultMove, isPress: true, delay: Self.defaultDelay)))
                    }
                }
                Spacer()
                Text("\(format.usedBytes(macro)) of \(format.capacity) bytes used")
                    .foregroundStyle(rows.isEmpty || format.fits(macro) ? Color.secondary : Color.red)
                    .monospacedDigit()
            }

            Text("Waits are stored in steps of \(format.waitStep) ms, from \(format.waitRange.lowerBound) ms to \(format.waitRange.upperBound / 1000) seconds. The mouse plays the macro itself, on any computer. Each button has one macro, shared by all profiles.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Store in Mouse") {
                    save(macro)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!format.fits(macro))
            }
        }
        .padding(18)
        .frame(width: 560)
    }

    /// A step dragged down lands after the step it is dropped on; dragged up, before it
    private func landsAfter(_ target: UUID) -> Bool {
        guard let from = rows.firstIndex(where: { $0.id == draggedRow }),
              let to = rows.firstIndex(where: { $0.id == target })
        else { return false }
        return to > from
    }

    private func move(rowWithID text: String?, onto target: UUID) -> Bool {
        guard let id = text.flatMap(UUID.init),
              id != target,
              let from = rows.firstIndex(where: { $0.id == id }),
              let to = rows.firstIndex(where: { $0.id == target })
        else { return false }
        rows.move(fromOffsets: [from], toOffset: to > from ? to + 1 : to)
        return true
    }

    private func addTap(_ input: Macro.Input) {
        rows.append(Row(step: Macro.Step(input: input, isPress: true, delay: Self.defaultDelay)))
        rows.append(Row(step: Macro.Step(input: input, isPress: false, delay: Self.defaultDelay)))
    }
}
