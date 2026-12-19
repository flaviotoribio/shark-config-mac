import AppKit
import SharkKit
import SwiftUI

enum Pane: String, CaseIterable, Identifiable {
    case overview, dpi, buttons, lighting, power, device, raw

    var id: Self { self }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .dpi: "DPI"
        case .buttons: "Buttons"
        case .lighting: "Lighting"
        case .power: "Power & Sensor"
        case .device: "Device Info"
        case .raw: "Raw Data"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "computermouse"
        case .dpi: "scope"
        case .buttons: "cursorarrow.click.2"
        case .lighting: "lightbulb"
        case .power: "powersleep"
        case .device: "info.circle"
        case .raw: "number"
        }
    }

    static let main: [Pane] = [.overview, .dpi, .buttons, .lighting, .power]
    static let advanced: [Pane] = [.device, .raw]
    static let scrolling: [Pane] = [.overview] + advanced
}

struct ContentView: View {
    private static let bluetoothDeniedNote = "To see a mouse on Bluetooth, allow Shark Config in System Settings > Privacy & Security > Bluetooth."
    @EnvironmentObject private var model: MouseModel
    @State private var pane: Pane? = .overview

    /// Wide enough for the longest section title
    static let sidebarWidth: CGFloat = 210
    private static let titlePadding = "\u{2002}"
    static let size = CGSize(width: sidebarWidth + 630, height: 664)

    var body: some View {
        // The sidebar is always visible, as in System Settings
        NavigationSplitView(columnVisibility: .constant(.all)) {
            List(selection: $pane) {
                Section("Mouse") {
                    ForEach(mainPanes) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }
                Section("Advanced") {
                    ForEach(Pane.advanced) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }
            }
            .navigationSplitViewColumnWidth(Self.sidebarWidth)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            detail
                .navigationTitle((pane ?? .overview).title)
                .navigationSubtitle(subtitle)
                .toolbar {
                    ToolbarItemGroup {
                        if model.mice.count > 1, let selected = model.selectedMouse {
                            Menu {
                                Picker("Mouse", selection: Binding(get: { selected }, set: { model.select(mouse: $0) })) {
                                    ForEach(model.mice) { Text($0.title).tag($0.id) }
                                }
                                .pickerStyle(.inline)
                                .labelsHidden()
                            } label: {
                                Text(verbatim: "\(Self.titlePadding)\(model.mice.first { $0.id == selected }?.title ?? "Mouse")\(Self.titlePadding)")
                            }
                            .help("More than one mouse is connected; this is the one shown")
                        }

                        if let profiles = model.settings?.profiles, !model.isDemo {
                            Menu {
                                Picker(
                                    "Profile",
                                    selection: Binding(
                                        get: { profiles.current },
                                        set: { model.selectProfile($0) }
                                    )
                                ) {
                                    ForEach(1...profiles.count, id: \.self) { Text("Profile \($0)").tag($0) }
                                }
                                .pickerStyle(.inline)
                                .labelsHidden()
                            } label: {
                                // A toolbar menu ignores padding on its label, and padding around
                                // it is left out of the hover highlight, so the title carries spaces
                                Text(verbatim: "\(Self.titlePadding)Profile \(profiles.current)\(Self.titlePadding)")
                            }
                            .help("The on-board profile the mouse is using; each has its own settings")
                            .disabled(!model.canWrite)
                        }

                        // While busy the button shows a spinner in place of its
                        // icon, so the toolbar never changes width
                        Button { model.refresh(askingAgain: true) } label: {
                            Label("Read Again", systemImage: "arrow.clockwise")
                                .opacity(isBusy ? 0 : 1)
                                .overlay { if isBusy { ProgressView().controlSize(.small) } }
                        }
                        .help("Read the settings from the mouse again")
                        .disabled(!model.canRefresh || model.isWriting)

                        Button { model.saveBackup() } label: {
                            Label("Save Backup…", systemImage: "externaldrive.badge.plus")
                        }
                        .help("Save all profiles, macros and Game Mode to a backup file")
                        .disabled(model.raw == nil || model.isWriting)

                        Button { model.restoreBackup() } label: {
                            Label("Restore Backup…", systemImage: "clock.arrow.circlepath")
                        }
                        .help("Put the settings from a backup file back into the mouse")
                        .disabled(!model.canRewrite || model.isDemo)
                    }
                }
        }
        .background(SidebarWidthLock(width: Self.sidebarWidth))
        // An open color panel belongs to one color button; it goes away with the page it was on
        .onChange(of: pane) { NSColorPanel.shared.close() }
        .onChange(of: model.settings?.profiles?.current) { NSColorPanel.shared.close() }
        .onChange(of: mainPanes) { if let pane, !(mainPanes + Pane.advanced).contains(pane) { self.pane = .overview } }
        .alert("The Change Wasn't Applied", isPresented: writeErrorShown) {
            Button("OK") {}
        } message: {
            Text(model.writeError ?? "")
        }
    }

    private var writeErrorShown: Binding<Bool> {
        Binding(get: { model.writeError != nil }, set: { if !$0 { model.writeError = nil } })
    }

    private var isBusy: Bool { model.phase == .reading || model.isWriting }

    /// Lighting is left out for a model without a lighting effect
    private var mainPanes: [Pane] {
        Pane.main.filter { $0 != .lighting || model.knownModel?.hasLighting != false }
    }

    private var subtitle: String {
        if model.isDemo { return "Demo data" }
        if let simulation = model.simulation { return "Simulated: \(simulation.title)" }
        guard let read = model.lastRead else { return "" }
        return "Read at \(read.formatted(date: .omitted, time: .shortened))"
    }

    @ViewBuilder private var detail: some View {
        if let settings = model.settings {
            Form {
                switch pane ?? .overview {
                case .overview: OverviewPane(settings: settings)
                case .dpi: DPIPane(dpi: settings.dpi)
                case .buttons: ButtonsPane(buttons: settings.buttons, layout: model.knownModel?.buttonLayout)
                case .lighting: LightingPane(lighting: settings.lighting)
                case .power: PowerPane(lighting: settings.lighting, sensor: settings.sensor)
                case .device: DevicePane(settings: settings)
                case .raw: RawPane()
                }
            }
            .formStyle(.grouped)
            // The window is sized so every settings section fits. The advanced ones scroll, and
            // so does the overview, whose warnings and notes can add up
            .scrollDisabled(!Pane.scrolling.contains(pane ?? .overview))
        } else {
            switch model.phase {
            case .failed(let message):
                ContentUnavailableView {
                    Label("Couldn't Read the Mouse", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(message)
                } actions: {
                    Button("Try Again") { model.refresh(askingAgain: true) }.disabled(!model.canRefresh)
                }
            case .choosingModel:
                ContentUnavailableView {
                    Label("Which Mouse Is This?", systemImage: "questionmark.circle")
                } description: {
                    Text("These models identify themselves the same way, and this mouse did not answer the read that tells them apart. Choosing the wrong one stores wrong DPI values.")
                } actions: {
                    VStack(spacing: 8) {
                        ForEach(model.modelChoices, id: \.displayName) { choice in
                            Button { model.choose(choice) } label: { Text(choice.displayName).frame(width: 220) }
                        }
                        Button("Try Again") { model.refresh(askingAgain: true) }
                            .buttonStyle(.link)
                            .disabled(!model.canRefresh)
                    }
                }
            case .reading:
                ProgressView("Reading settings…")
            case .waitingForMouse:
                ContentUnavailableView(
                    "Waiting for the Mouse",
                    systemImage: "antenna.radiowaves.left.and.right",
                    description: Text(
                        "The 2.4G dongle is connected. Switch the mouse to 2.4G mode and click one of its buttons; it appears here once it reports in."
                            + (model.isBluetoothDenied ? " " + Self.bluetoothDeniedNote : "")
                    )
                )
            case .unsupported:
                ContentUnavailableView {
                    Label(model.modelName, systemImage: "computermouse")
                } description: {
                    if let battery = model.battery {
                        Text("Battery \(battery.percent)%\(battery.isCharging ? ", charging" : "")")
                    }
                    Text("This app doesn't know this model, so it only shows its battery and sends it nothing.")
                }
            default:
                ContentUnavailableView(
                    "No Mouse Connected",
                    systemImage: "computermouse",
                    description: Text(
                        model.isBluetoothDenied
                            ? "Connect the mouse with its USB cable or plug in its 2.4G dongle. " + Self.bluetoothDeniedNote
                            : "Connect the mouse with its USB cable, plug in its 2.4G dongle or pair it over Bluetooth. It appears here automatically."
                    )
                )
            }
        }
    }
}

// MARK: - Shared pieces

/// A row shown when a report's checksum does not match its contents
struct ChecksumWarning: View {
    let isOK: Bool

    var body: some View {
        if !isOK {
            Label("This data failed its checksum and may be wrong.", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        }
    }
}

/// A row shown where the mouse did not return the settings a section holds
struct AssumedWarning: View {
    @EnvironmentObject private var model: MouseModel
    let keys: [ReportKey]

    var body: some View {
        if keys.contains(where: model.isMissing) {
            Label(
                "The mouse did not return these settings. They show the factory defaults, then what this app sent, and a change here sends all of them.",
                systemImage: "exclamationmark.triangle.fill"
            )
            .foregroundStyle(.orange)
        }
        if keys.contains(where: model.unconfirmed.contains) {
            Label("The mouse did not confirm the last change.", systemImage: "questionmark.circle.fill")
                .foregroundStyle(.orange)
        }
    }
}

struct MissingReport: View {
    var body: some View {
        Text("Not available for this mouse.").foregroundStyle(.secondary)
    }
}

struct ColorDot: View {
    let color: RGB
    var size: CGFloat = 14

    var body: some View {
        Circle()
            .fill(Color(color))
            .overlay(Circle().strokeBorder(.primary.opacity(0.15)))
            .frame(width: size, height: size)
    }
}

extension Color {
    init(_ rgb: RGB) {
        self.init(red: Double(rgb.r) / 255, green: Double(rgb.g) / 255, blue: Double(rgb.b) / 255)
    }
}

func onOff(_ value: Bool) -> String { value ? "On" : "Off" }

/// Short enough to stay on one line beside a slider
func duration(seconds: Int) -> String {
    let minutes = seconds / 60
    let rest = seconds % 60
    if minutes == 0 { return "\(rest) s" }
    return rest == 0 ? "\(minutes) min" : "\(minutes) min \(rest) s"
}
