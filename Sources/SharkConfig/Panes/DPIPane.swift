import SharkKit
import SwiftUI

struct DPIPane: View {
    @EnvironmentObject private var model: MouseModel
    let dpi: DPISettings?

    var body: some View {
        if let dpi, let encoding = model.knownModel?.dpiEncoding, model.dpiDraft != nil, !model.isDemo {
            editor(current: dpi, encoding: encoding)
        } else if let dpi {
            readOnly(dpi)
        } else {
            MissingReport()
        }
    }

    private var draft: Binding<DPIDraft> {
        Binding(get: { model.dpiDraft! }, set: { model.dpiDraft = $0 })
    }

    @ViewBuilder private func editor(current: DPISettings, encoding: DPIEncoding) -> some View {
        let count = draft.wrappedValue.stageCount

        Section {
            ChecksumWarning(isOK: current.checksumOK)
            AssumedWarning(keys: [.dpi])
            Picker("Number of Stages", selection: stageCount) {
                ForEach(1...8, id: \.self) { Text(verbatim: "\($0)").tag($0) }
            }
        } footer: {
            Text("The DPI button on the mouse cycles through this many stages.")
        }

        Section {
            ForEach(0..<count, id: \.self) { index in
                DPIStageRow(
                    encoding: encoding,
                    index: index,
                    stage: draft.stages[index],
                    isActive: draft.wrappedValue.activeStage == index,
                    makeActive: { model.dpiDraft?.activeStage = index }
                )
            }
        } header: {
            Text("Stages")
        } footer: {
            Text("Select the circle to choose the stage in use. The color is what the mouse shows when that stage is selected.")
        }

        Section {
            HStack {
                if model.dpiHasChanges {
                    Text("Changes aren't on the mouse yet.").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Revert") { model.revertDPI() }
                    .disabled(!model.dpiHasChanges || model.isWriting)
                Button("Apply") { model.applyDPI() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    // Defaults standing in for unread settings can be sent as they are
                    .disabled((!model.dpiHasChanges && !model.assumed.contains(.dpi)) || !model.canWrite)
            }
        }
    }

    /// Lowering the count below the stage in use moves "in use" to the last stage left
    private var stageCount: Binding<Int> {
        Binding(get: { model.dpiDraft?.stageCount ?? 1 }, set: { count in
            model.dpiDraft?.stageCount = count
            if let active = model.dpiDraft?.activeStage, active >= count {
                model.dpiDraft?.activeStage = count - 1
            }
        })
    }

    @ViewBuilder private func readOnly(_ dpi: DPISettings) -> some View {
        Section("Stages") {
            ForEach(Array(dpi.stages.enumerated()), id: \.offset) { index, stage in
                LabeledContent {
                    Text(stage.isEnabled ? (stage.dpi.map { "\($0.formatted()) DPI" } ?? "Unknown") : "Off")
                        .monospacedDigit()
                } label: {
                    HStack(spacing: 10) {
                        ColorDot(color: stage.color)
                        Text("Stage \(index + 1)\(index == dpi.activeStage ? " (in use)" : "")")
                    }
                }
                .opacity(stage.isEnabled ? 1 : 0.4)
            }
        }
    }
}

/// One editable stage: in-use selector, color, slider and exact value
struct DPIStageRow: View {
    let encoding: DPIEncoding
    let index: Int
    @Binding var stage: DPIDraft.Stage
    let isActive: Bool
    let makeActive: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: makeActive) {
                Image(systemName: isActive ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 15))
                    .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)
            .help(isActive ? "This stage is in use" : "Use this stage")
            .accessibilityLabel("Use stage \(index + 1)")
            .accessibilityAddTraits(isActive ? .isSelected : [])

            ColorPicker("Stage \(index + 1) color", selection: color, supportsOpacity: false)
                .labelsHidden()

            Text("Stage \(index + 1)")
                .frame(width: 56, alignment: .leading)

            Slider(
                value: sliderPosition,
                in: 0...Double(encoding.values.count - 1)
            )
            .accessibilityLabel("Stage \(index + 1) DPI")

            TextField("DPI", value: typedDPI, format: .number.grouping(.never))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 64)

            Stepper("Stage \(index + 1) DPI", value: stepperPosition, in: 0...(encoding.values.count - 1))
                .labelsHidden()
        }
    }

    /// The slider moves through the values the mouse supports, which are not evenly spaced
    private var sliderPosition: Binding<Double> {
        Binding(
            get: { Double(encoding.index(of: stage.dpi)) },
            set: { stage.dpi = value(at: Int($0.rounded())) }
        )
    }

    private var stepperPosition: Binding<Int> {
        Binding(get: { encoding.index(of: stage.dpi) }, set: { stage.dpi = value(at: $0) })
    }

    private func value(at index: Int) -> Int {
        encoding.values[min(max(index, 0), encoding.values.count - 1)]
    }

    /// A typed value is rounded to the nearest one the mouse supports
    private var typedDPI: Binding<Int> {
        Binding(get: { stage.dpi }, set: { stage.dpi = encoding.nearest($0) })
    }

    private var color: Binding<Color> {
        Binding(get: { Color(stage.color) }, set: { new in
            if let rgb = RGB(new) { stage.color = rgb }
        })
    }
}
