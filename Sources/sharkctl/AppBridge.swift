import AppKit
import SharkKit

/// The tool reaches every mouse through the app, open or started unseen for the occasion: two
/// programs talking to one mouse mix up each other's answers, and macOS lets only the app use
/// Bluetooth
enum AppBridge {
    private static let startTimeout: TimeInterval = 10
    /// Asking twice for an app that is on its way up would open its window
    private static let restartPause: TimeInterval = 3
    private static let settleTimeout: TimeInterval = 8

    /// The connected mice, in the order they are numbered: by cable, on Bluetooth, then the
    /// dongle. A mouse on its cable is used at once unless all of them are wanted
    static func attachMice(to monitor: MouseMonitor, waitingForAll: Bool) throws -> [MouseConnection] {
        if BridgePort.ask(.mice) == nil {
            guard startHiddenApp() else { throw ToolError.appNotReached }
        }
        var found: [BridgeMouse]?
        var hasSettled = false
        var isBluetoothDenied = false
        wait(upTo: settleTimeout) {
            guard case .mice(let mice, let isSettled, let isDenied) = BridgePort.ask(.mice) else { return true }
            found = mice
            isBluetoothDenied = isDenied
            hasSettled = isSettled || (!waitingForAll && mice.contains { $0.isOnCable })
            return hasSettled
        }
        guard let found else { throw ToolError.appNotReached }
        if !hasSettled { printError("sharkctl: Shark Config is still looking for mice on Bluetooth. If macOS asks, allow it to use Bluetooth.") }
        // Said only where a mouse on Bluetooth could be the one that is missing
        if isBluetoothDenied, waitingForAll || !found.contains(where: \.isOnCable) {
            printError("sharkctl: Shark Config is not allowed to use Bluetooth, so a mouse connected that way is not seen. Answer the question macOS asks, or allow it in System Settings > Privacy & Security > Bluetooth.")
        }
        monitor.attach(remote: found, through: BridgePort.ask)
        return monitor.connected
    }

    /// Only a tool inside the app's bundle has an app to start. Several tools starting at once
    /// take turns here, so that a single copy of the app is started and none of them opens
    /// its window by asking for it twice
    private static func startHiddenApp() -> Bool {
        let bundle = Bundle.main.bundleURL
        guard bundle.pathExtension == "app", let id = Bundle.main.bundleIdentifier else { return false }
        let lock = open(NSTemporaryDirectory() + id + ".start.lock", O_CREAT | O_RDWR, 0o600)
        guard lock >= 0, flock(lock, LOCK_EX) == 0 else { return false }
        defer {
            flock(lock, LOCK_UN)
            close(lock)
        }
        let deadline = Date().addingTimeInterval(startTimeout)
        var lastStart: Date?
        while BridgePort.ask(.mice) == nil, Date() < deadline {
            // A copy that is on its way up, or down, is left to finish
            let isDue = lastStart.map { Date().timeIntervalSince($0) > restartPause } ?? true
            if isDue, NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty {
                lastStart = Date()
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = false
                configuration.addsToRecentItems = false
                configuration.arguments = [BridgePort.windowlessArgument]
                NSWorkspace.shared.openApplication(at: bundle, configuration: configuration)
            }
            spin(0.2)
        }
        return true
    }
}
