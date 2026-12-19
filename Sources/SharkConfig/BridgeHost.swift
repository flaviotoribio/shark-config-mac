import AppKit
import SharkKit

/// Answers the command-line tool, which reaches every mouse through the app
@MainActor
final class BridgeHost {
    private var port: BridgePort?

    /// `onChange` is called after the tool sent a mouse something
    func start(answering monitor: MouseMonitor, onChange: @escaping @MainActor () -> Void) {
        guard port == nil else { return }
        port = BridgePort { request in
            let reply = monitor.answer(request)
            if case .send = request { Task { @MainActor in onChange() } }
            return reply
        }
    }
}

/// The app starts without a window when the command-line tool needs it and none is open: no
/// Dock icon, nothing read from the mouse on its own. Opening the app then shows the window
/// of that same running copy; left alone, it quits once the tool has stopped asking
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let windowlessArgument = "--serve"
    private(set) static var isWindowless = CommandLine.arguments.contains(windowlessArgument)

    private var idleTimer: Timer?
    private var quitTimer: Timer?

    private static let idleLimit: TimeInterval = 10
    /// How long quitting waits for the tool to finish what it is in the middle of
    private static let quitPatience: TimeInterval = 5

    private var model: MouseModel { MouseModel.shared }

    func applicationWillFinishLaunching(_ notification: Notification) {
        if Self.isWindowless { NSApp.setActivationPolicy(.accessory) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard Self.isWindowless else { return }
        NSApp.windows.forEach { $0.close() }
        model.serve()
        idleTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.quitIfIdle() }
        }
    }

    private func quitIfIdle() {
        // Quitting would take down the question macOS may be asking about Bluetooth
        guard Self.isWindowless, model.monitor.isSettled, model.monitor.idleTime > Self.idleLimit else { return }
        NSApp.terminate(nil)
    }

    /// The user opened the app while it was running without a window
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWindow()
        return true
    }

    private func showWindow() {
        guard Self.isWindowless else { return }
        Self.isWindowless = false
        idleTimer?.invalidate()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        // Only a view can open a window of the app, and the menu holds the one that does
        for menu in NSApp.mainMenu?.items.compactMap(\.submenu) ?? [] {
            let item = menu.indexOfItem(withTitle: MainWindowCommand.title)
            if item >= 0 { return menu.performActionForItem(at: item) }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !Self.isWindowless }

    /// A change the tool is in the middle of sending is let through first
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.monitor.isLent else { return .terminateNow }
        let deadline = Date().addingTimeInterval(Self.quitPatience)
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, !self.model.monitor.isLent || Date() > deadline else { return }
                timer.invalidate()
                sender.reply(toApplicationShouldTerminate: true)
            }
        }
        // While it waits to quit, the app runs its loop in a mode of its own
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .modalPanel)
        quitTimer = timer
        return .terminateLater
    }
}
