import AppKit

/// Keeps the system color panel on the same screen as the app's window. macOS opens it wherever it
/// was last left, which can be another monitor. A panel that is open, or already on the right
/// screen, is never moved
@MainActor
final class ColorPanelPlacement {
    private var observers: [NSObjectProtocol] = []
    private static let gap: CGFloat = 12

    func start() {
        guard observers.isEmpty else { return }
        let names = [
            NSWindow.didBecomeKeyNotification,
            NSWindow.didMoveNotification,
            NSWindow.didChangeScreenNotification,
        ]
        observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { notification in
                guard let window = notification.object as? NSWindow else { return }
                MainActor.assumeIsolated { Self.bringPanel(to: window) }
            }
        }
    }

    private static func bringPanel(to window: NSWindow) {
        let panel = NSColorPanel.shared
        guard window !== panel, !(window is NSPanel), !panel.isVisible, let screen = window.screen else { return }
        guard !screen.frame.contains(CGPoint(x: panel.frame.midX, y: panel.frame.midY)) else { return }
        panel.setFrameOrigin(origin(for: panel.frame.size, beside: window.frame, within: screen.visibleFrame))
    }

    /// To the right of the window if there is room, otherwise to its left,
    /// otherwise inside the screen's right edge; top edges aligned
    static func origin(for size: CGSize, beside window: CGRect, within screen: CGRect) -> CGPoint {
        var x = window.maxX + gap
        if x + size.width > screen.maxX { x = window.minX - gap - size.width }
        if x < screen.minX { x = screen.maxX - size.width }
        let y = min(max(window.maxY - size.height, screen.minY), screen.maxY - size.height)
        return CGPoint(x: x, y: y)
    }
}
