import AppKit

/// Keeps the opacity slider out of the system color panel. The mouse stores plain RGB, and the
/// panel brings the slider back when a color well is clicked a second time
@MainActor
final class ColorPanelOpacity {
    private var observation: NSKeyValueObservation?

    func start() {
        guard observation == nil else { return }
        observation = NSColorPanel.shared.observe(\.showsAlpha, options: [.initial, .new]) { panel, _ in
            MainActor.assumeIsolated {
                if panel.showsAlpha { panel.showsAlpha = false }
            }
        }
    }
}
