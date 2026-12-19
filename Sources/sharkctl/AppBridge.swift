import AppKit
import SharkKit

/// Mice on Bluetooth are reached through the app: macOS lets it use Bluetooth, and ends a
/// command-line tool that tries
enum AppBridge {
    private static let startTimeout: TimeInterval = 5
    private static let settleTimeout: TimeInterval = 8

    static func attachMice(to monitor: MouseMonitor) {
        if BridgePort.ask(.mice) == nil {
            guard startHiddenApp() else { return }
            wait(upTo: startTimeout) { BridgePort.ask(.mice) != nil }
        }
        var found: [BridgeMouse] = []
        var hasSettled = false
        wait(upTo: settleTimeout) {
            guard case .mice(let mice, let isSettled) = BridgePort.ask(.mice) else { return true }
            found = mice
            hasSettled = isSettled
            return isSettled
        }
        if !hasSettled { printError("sharkctl: Shark Config is still looking for mice on Bluetooth. If macOS asks, allow it to use Bluetooth.") }
        monitor.attach(remote: found, through: BridgePort.ask)
    }

    /// Only a tool inside the app's bundle has an app to start
    private static func startHiddenApp() -> Bool {
        let bundle = Bundle.main.bundleURL
        guard bundle.pathExtension == "app" else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.activates = false
        configuration.addsToRecentItems = false
        configuration.arguments = ["--serve"]
        NSWorkspace.shared.openApplication(at: bundle, configuration: configuration)
        return true
    }
}
