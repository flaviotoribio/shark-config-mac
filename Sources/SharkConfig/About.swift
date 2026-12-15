import AppKit

enum About {
    static let author = "Flavio Toribio"
    static let repository = URL(string: "https://github.com/flaviotoribio/shark-config-mac")!
    static let issues = repository.appendingPathComponent("issues")
    static let releases = repository.appendingPathComponent("releases")

    static var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? ProcessInfo.processInfo.processName
    }

    private static weak var panel: NSWindow?

    static func showPanel() {
        let windowsBefore = NSApp.windows
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
        NSApp.activate(ignoringOtherApps: true)
        if panel == nil {
            panel = NSApp.windows.first { window in !windowsBefore.contains { $0 === window } }
        }
        // The panel opens on the main screen; move it over the app's window
        let appWindow = windowsBefore.first { $0.isVisible && $0.canBecomeMain }
        if let panel, let appWindow {
            center(panel, over: appWindow)
        }
    }

    private static func center(_ panel: NSWindow, over window: NSWindow) {
        let origin = NSPoint(
            x: window.frame.midX - panel.frame.width / 2,
            y: window.frame.midY - panel.frame.height / 2
        )
        panel.setFrameOrigin(origin)
    }

    private static var credits: NSAttributedString {
        let centered = NSMutableParagraphStyle()
        centered.alignment = .center
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: centered,
        ]
        let text = NSMutableAttributedString(string: "Made by \(author)", attributes: attributes)
        var link = attributes
        link[.link] = repository
        text.append(NSAttributedString(string: "\nGitHub", attributes: link))
        return text
    }
}
