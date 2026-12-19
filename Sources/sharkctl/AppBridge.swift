import AppKit
import SharkKit

/// The tool reaches every mouse through the app, open or started unseen for the occasion: two
/// programs talking to one mouse mix up each other's answers, and macOS lets only the app use
/// Bluetooth
enum AppBridge {
    private static let startTimeout: TimeInterval = 5
    private static let settleTimeout: TimeInterval = 8

    /// The connected mice, in the order they are numbered: by cable, on Bluetooth, then the
    /// dongle. A mouse on its cable is used at once unless all of them are wanted
    static func attachMice(to monitor: MouseMonitor, waitingForAll: Bool) throws -> [MouseConnection] {
        if BridgePort.ask(.mice) == nil {
            guard startHiddenApp() else { throw ToolError.appNotReached }
            wait(upTo: startTimeout) { BridgePort.ask(.mice) != nil }
        }
        var found: [BridgeMouse]?
        var hasSettled = false
        wait(upTo: settleTimeout) {
            guard case .mice(let mice, let isSettled) = BridgePort.ask(.mice) else { return true }
            found = mice
            hasSettled = isSettled || (!waitingForAll && mice.contains { $0.isOnCable })
            return hasSettled
        }
        guard let found else { throw ToolError.appNotReached }
        if !hasSettled { printError("sharkctl: Shark Config is still looking for mice on Bluetooth. If macOS asks, allow it to use Bluetooth.") }
        monitor.attach(remote: found, through: BridgePort.ask)
        return monitor.connected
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
