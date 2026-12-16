import SharkKit
import SwiftUI

struct LightingPane: View {
    @EnvironmentObject private var model: MouseModel
    let lighting: Lighting?
    /// Color changes arrive continuously while dragging in the color panel;
    /// only the last one is sent, after a short pause
    @State private var colorTask: Task<Void, Never>?
    @State private var pickedColor: Color?

    var body: some View {
        if let lighting {
            let effect = LightingEffect(lighting)
            Section {
                ChecksumWarning(isOK: lighting.checksumOK)
                AssumedWarning(keys: [.lighting])
                Picker("Mode", selection: Binding(get: { effect.mode }, set: { mode in
                    var new = effect
                    new.mode = mode
                    model.setLightingEffect(new)
                })) {
                    ForEach(Lighting.modeNames.indices, id: \.self) { Text(Lighting.modeNames[$0]).tag($0) }
                }
                // The picker's own label sits above the middle of its color well
                HStack {
                    Text("Color")
                    Spacer()
                    ColorPicker(
                        "Color",
                        selection: Binding(get: { pickedColor ?? Color(effect.color) }, set: { new in
                            pickedColor = new
                            colorTask?.cancel()
                            colorTask = Task {
                                try? await Task.sleep(for: .milliseconds(400))
                                guard !Task.isCancelled, let rgb = RGB(new) else { return }
                                var changed = effect
                                changed.color = rgb
                                model.setLightingEffect(changed)
                                pickedColor = nil
                            }
                        }),
                        supportsOpacity: false
                    )
                    .labelsHidden()
                }
                CommitSlider(
                    title: "Brightness",
                    value: effect.brightness,
                    range: 1...8,
                    text: { "\($0) of 8" }
                ) { value in
                    var new = effect
                    new.brightness = value
                    model.setLightingEffect(new)
                }
                CommitSlider(
                    title: "Speed",
                    value: effect.speed,
                    range: 1...8,
                    text: { "\($0) of 8" }
                ) { value in
                    var new = effect
                    new.speed = value
                    model.setLightingEffect(new)
                }
            } header: {
                Text("Effect")
            } footer: {
                Text("Models without RGB lighting, such as the R1, store these settings but show no visible effect.")
            }
            .disabled(!model.canWrite)
        } else {
            MissingReport()
        }
    }
}
