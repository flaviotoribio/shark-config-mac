import AppKit
import SharkKit

/// Answers the command-line tool, which reaches every mouse through the app
@MainActor
final class BridgeHost {
    private var port: BridgePort?
    private var retry: Timer?

    private static let retryInterval: TimeInterval = 3

    /// `onChange` is called after the tool sent a mouse something
    func start(answering monitor: MouseMonitor, onChange: @escaping @MainActor () -> Void) {
        open(answering: monitor, onChange: onChange)
        // A hidden copy started by the tool may hold the port; it leaves it when the tool is done
        retry = Timer.scheduledTimer(withTimeInterval: Self.retryInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.open(answering: monitor, onChange: onChange) }
        }
    }

    private func open(answering monitor: MouseMonitor, onChange: @escaping @MainActor () -> Void) {
        guard port == nil else { return }
        port = BridgePort { request in
            let reply = monitor.answer(request)
            if case .send = request { Task { @MainActor in onChange() } }
            return reply
        }
    }

    static let helperArgument = "--serve"
    private static let helperIdleLimit: TimeInterval = 10

    /// The hidden copy of the app the tool starts when none is open: no window, no Dock icon,
    /// and it quits once the tool has stopped asking
    static func runHelper() -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let monitor = MouseMonitor()
        var lastRequest = Date()
        let port = BridgePort { request in
            DispatchQueue.main.async { lastRequest = Date() }
            return monitor.answer(request)
        }
        guard let port else { exit(0) }
        try? monitor.start()
        monitor.startBluetooth()
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            // Quitting would take down the question macOS may be asking about Bluetooth
            if monitor.isSettled, Date().timeIntervalSince(lastRequest) > helperIdleLimit { exit(0) }
        }
        withExtendedLifetime(port) { app.run() }
        exit(0)
    }
}
