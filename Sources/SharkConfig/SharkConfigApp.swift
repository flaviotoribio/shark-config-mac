import AppKit
import SwiftUI

@main
struct SharkConfigApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = MouseModel.shared
    @StateObject private var acceleration = PointerAcceleration()
    private let colorPanelPlacement = ColorPanelPlacement()
    private let colorPanelOpacity = ColorPanelOpacity()
    static let windowID = "main"
    private static let simulation = Simulation.named(in: CommandLine.arguments)

    var body: some Scene {
        Window(About.appName, id: Self.windowID) {
            ContentView()
                .environmentObject(model)
                .environmentObject(acceleration)
                // One fixed size that fits the tallest section: the DPI editor with all 8 stages
                .frame(width: ContentView.size.width, height: ContentView.size.height)
                .task {
                    colorPanelPlacement.start()
                    colorPanelOpacity.start()
                    model.acceleration = acceleration
                    model.start(
                        demo: CommandLine.arguments.contains("--demo"),
                        simulation: Self.simulation
                    )
                }
        }
        .windowResizability(.contentSize)
        .launchingWithoutWindow(AppDelegate.isWindowless)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About \(About.appName)") { About.showPanel() }
                Button("Check for Updates…") { NSWorkspace.shared.open(About.releases) }
            }
            CommandGroup(before: .windowArrangement) { MainWindowCommand() }
            CommandGroup(replacing: .help) {
                Button("Report an Issue…") { NSWorkspace.shared.open(About.issues) }
                Divider()
                Toggle("Debug Logging", isOn: Binding(get: { model.isLogging }, set: { model.setLogging($0) }))
                Button("Save Debug Log As…") { model.saveLog() }
                    .disabled(!model.hasLog)
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save Backup…") { model.saveBackup() }
                    .keyboardShortcut("s")
                    .disabled(model.raw == nil)
                Button("Restore Backup…") { model.restoreBackup() }
                    .keyboardShortcut("o")
                    .disabled(!model.canRewrite || model.isDemo)
            }
            if Self.simulation != nil {
                CommandMenu("Simulate") {
                    ForEach(Simulation.allCases) { simulation in
                        Toggle(
                            simulation.title,
                            isOn: Binding(get: { model.simulation == simulation }, set: { _ in model.simulate(simulation) })
                        )
                    }
                    Divider()
                    Toggle(
                        "Mouse Is Asleep",
                        isOn: Binding(get: { model.simulatedMouseIsAsleep }, set: { model.setSimulatedMouseAsleep($0) })
                    )
                }
            }
            CommandMenu("Mouse") {
                Button("Read Settings Again") { model.refresh() }
                    .keyboardShortcut("r")
                    .disabled(!model.canRefresh)
                Button("Reconnect Mouse") { model.reconnect() }
                    .keyboardShortcut("k")
                    .disabled(!model.canReconnect)
                Divider()
                Button("Reset Profile to Factory Defaults…") { model.resetProfile() }
                    .disabled(!model.canRewrite || model.isDemo)
                Button("Reset Entire Mouse to Factory Defaults…") { model.resetEverything() }
                    .disabled(!model.canRewrite || model.isDemo)
                Divider()
                Toggle(
                    "Game Mode (No Pointer Acceleration)",
                    isOn: Binding(get: { acceleration.isOff }, set: { acceleration.setOff($0) })
                )
                .keyboardShortcut("g")
                if let profiles = model.settings?.profiles, !model.isDemo {
                    Divider()
                    ForEach(1...profiles.count, id: \.self) { number in
                        Toggle(
                            "Profile \(number)",
                            isOn: Binding(
                                get: { profiles.current == number },
                                set: { _ in model.selectProfile(number) }
                            )
                        )
                        .keyboardShortcut(KeyEquivalent(Character(String(number))))
                        .disabled(!model.canWrite)
                    }
                }
                if model.mice.count > 1 {
                    Divider()
                    ForEach(model.mice) { mouse in
                        Toggle(
                            mouse.title,
                            isOn: Binding(get: { model.selectedMouse == mouse.id }, set: { _ in model.select(mouse: mouse.id) })
                        )
                    }
                }
            }
        }
    }
}

/// Brings the window back after it was closed, or shows it for the first time when the app
/// was started without one
struct MainWindowCommand: View {
    @Environment(\.openWindow) private var openWindow
    static let title = About.appName

    var body: some View {
        Button(Self.title) { openWindow(id: SharkConfigApp.windowID) }
            .keyboardShortcut("0")
    }
}

private extension Scene {
    /// Before macOS 15 the window is closed as soon as the app has launched instead
    func launchingWithoutWindow(_ isWindowless: Bool) -> some Scene {
        if #available(macOS 15, *) {
            return defaultLaunchBehavior(isWindowless ? .suppressed : .automatic)
        }
        return self
    }
}
