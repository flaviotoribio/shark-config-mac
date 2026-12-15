import AppKit
import SharkKit
import SwiftUI

/// A slider row that shows its value while dragging and sends it on release,
/// so the mouse gets one change per adjustment
struct CommitSlider: View {
    let title: String
    let value: Int
    let range: ClosedRange<Int>
    let text: (Int) -> String
    let commit: (Int) -> Void
    @State private var position: Double?

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 12) {
                Slider(
                    value: Binding(get: { position ?? Double(value) }, set: { position = $0.rounded() }),
                    in: Double(range.lowerBound)...Double(range.upperBound)
                ) { editing in
                    if !editing, let final = position {
                        commit(Int(final))
                        position = nil
                    }
                }
                .frame(width: 200)
                .accessibilityLabel(title)
                Text(text(Int(position ?? Double(value))))
                    .monospacedDigit()
                    .lineLimit(1)
                    .frame(width: 110, alignment: .trailing)
            }
        }
    }
}

/// A control's title with a help button that explains it in a popover
struct HelpLabel: View {
    let title: String
    let help: String
    @State private var isShown = false

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
            HelpLink { isShown = true }
                .controlSize(.small)
                .accessibilityLabel("About \(title)")
                .popover(isPresented: $isShown, arrowEdge: .bottom) {
                    Text(help)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: 280, alignment: .leading)
                        .padding(14)
                }
        }
    }
}

extension RGB {
    init?(_ color: Color) {
        guard let c = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        self.init(
            r: UInt8((c.redComponent * 255).rounded()),
            g: UInt8((c.greenComponent * 255).rounded()),
            b: UInt8((c.blueComponent * 255).rounded())
        )
    }
}
