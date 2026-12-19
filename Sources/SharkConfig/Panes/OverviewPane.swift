import SharkKit
import SwiftUI

struct OverviewPane: View {
    @EnvironmentObject private var model: MouseModel
    @EnvironmentObject private var acceleration: PointerAcceleration
    let settings: MouseSettings

    var body: some View {
        Section {
            HStack(spacing: 14) {
                Image(systemName: "computermouse.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(.white)
                    .frame(width: 52, height: 52)
                    .background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.modelName).font(.title3.weight(.semibold))
                    Text(connectionText).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
        }

        if model.isSilent {
            Section {
                Label {
                    Text("This mouse did not answer any request to read its settings. Everything shown is the model's factory defaults, not what the mouse holds. Changes are still sent.")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                Button("Read Again") { model.refresh(askingAgain: true) }.disabled(!model.canRefresh || model.isWriting)
            }
        }

        Section {
            if let battery = model.battery {
                LabeledContent {
                    HStack(spacing: 10) {
                        ProgressView(value: Double(battery.percent), total: 100)
                            .frame(width: 140)
                            .tint(battery.percent <= 20 && !battery.isCharging ? .red : .green)
                        Text("\(battery.percent)%").monospacedDigit()
                    }
                } label: {
                    Label(batteryStatus(battery), systemImage: batterySymbol(battery))
                }
            } else if model.isBatterySilent {
                Text("This mouse has not reported its battery over the cable. Some only do through the 2.4G dongle.")
                    .foregroundStyle(.secondary)
            } else {
                Text("Waiting for the mouse to report its battery…").foregroundStyle(.secondary)
            }
        } header: {
            Text("Battery")
        } footer: {
            if model.isBatteryFromService {
                Text("This level comes from the Bluetooth battery service. The mouse has not reported one itself.")
            } else if model.knownModel?.batteryInTenths == true {
                Text("This mouse reports its battery level in steps of 10%.")
            }
        }

        Section {
            LabeledContent("Firmware", value: model.firmware?.text ?? "Unknown")
            if !model.isSilent { AssumedWarning(keys: [.polling]) }
            if let polling = settings.polling {
                if model.isDemo || !model.canChange(.polling) {
                    LabeledContent("Polling Rate", value: polling.hertz.map { "\($0) Hz" } ?? "Unknown")
                } else {
                    RatePicker(
                        title: "Polling Rate",
                        rates: model.knownModel?.pollingRates(isWired: model.isWired) ?? polling.scheme.rates,
                        current: polling.hertz,
                        code: polling.code
                    ) { model.setPollingRate(hertz: $0) }
                    if !polling.scheme.receiverRates.isEmpty {
                        RatePicker(
                            title: "With High-Speed Receiver",
                            rates: polling.scheme.receiverRates,
                            current: polling.receiverHertz,
                            code: polling.code
                        ) {
                            model.setReceiverPollingRate(hertz: $0)
                        }
                    }
                }
            }
            if let dpi = settings.dpi, !model.assumed.contains(.dpi) {
                LabeledContent("Current DPI") {
                    HStack(spacing: 8) {
                        if dpi.stages.indices.contains(dpi.activeStage) {
                            ColorDot(color: dpi.stages[dpi.activeStage].color, size: 11)
                        }
                        Text(dpi.activeDPI.map { $0.formatted() } ?? "Unknown")
                        Text("Stage \(dpi.activeStage + 1) of \(dpi.enabledCount)").foregroundStyle(.secondary)
                    }
                }
            }
            if let lighting = settings.lighting, model.knownModel?.hasLighting != false, !model.assumed.contains(.lighting) {
                LabeledContent("Lighting", value: lighting.modeName)
            }
            if let profiles = settings.profiles, !model.isDemo {
                Picker("Profiles", selection: Binding(get: { profiles.count }, set: { model.setProfileCount($0) })) {
                    ForEach(1...ProfileSettings.maximumCount, id: \.self) { Text(verbatim: "\($0)").tag($0) }
                }
                .disabled(!model.canWrite)
            }
        } header: {
            Text("At a Glance")
        } footer: {
            if !model.canChange(.polling) {
                Text("Over Bluetooth the app sets DPI, sensor options, buttons, lighting and power timers. The polling rate, "
                    + "profiles, macros, resets and restoring a backup need the cable or the 2.4G dongle.")
            } else if !model.isWired, settings.polling?.scheme.rates.contains(where: { $0 > 1000 }) == true {
                Text("Rates above 1000 Hz are offered when the mouse is connected by cable.")
            } else if settings.polling?.scheme.rates.contains(where: { $0 > 1000 }) == true
                || settings.polling?.scheme.receiverRates.isEmpty == false {
                Text("Rates above 1000 Hz need the high-speed receiver.")
            }
        }

        Section {
            Toggle(isOn: Binding(get: { acceleration.isOff }, set: { acceleration.setOff($0) })) {
                HelpLabel(
                    title: "Game Mode",
                    help: "macOS normally moves the pointer further the faster the mouse moves. "
                        + "Game Mode turns that acceleration off for every mouse, so the same hand movement always "
                        + "turns the same amount in games. It stays off until you switch it back here, even if this app is closed."
                )
            }
            if !model.isDemo {
                LabeledContent {
                    Button("Reconnect") { model.reconnect() }
                        .disabled(!model.canReconnect)
                } label: {
                    HelpLabel(
                        title: "Stuck or Late Clicks",
                        help: "If clicks start to stick or arrive late, reconnecting usually clears it. "
                            + "It does what unplugging the mouse and plugging it back in does, without touching the cable. "
                            + "On the 2.4G dongle it is the dongle that is reconnected. No setting changes."
                    )
                }
                LabeledContent("Factory Defaults") {
                    HStack {
                        Button("Reset Profile \(settings.profiles?.current ?? 1)…") { model.resetProfile() }
                        Button("Reset Entire Mouse…") { model.resetEverything() }
                    }
                    .disabled(!model.canRewrite)
                }
            }
        }
        .alert(
            "Game Mode Didn't Change",
            isPresented: Binding(
                get: { acceleration.error != nil },
                set: { if !$0 { acceleration.error = nil } }
            )
        ) {
            Button("OK") {}
        } message: {
            Text(acceleration.error ?? "")
        }
    }

    private var connectionText: String {
        if model.isDemo { return "Demo data, no mouse connected" }
        switch model.transport {
        case .cable: return "Connected by USB cable"
        case .dongle: return "Connected through the 2.4G dongle"
        case .bluetooth: return "Connected over Bluetooth"
        }
    }

    private func batteryStatus(_ battery: Battery) -> String {
        battery.isCharging ? "Charging" : battery.isFull ? "Fully Charged" : "On Battery"
    }

    private func batterySymbol(_ battery: Battery) -> String {
        if battery.isCharging { return "battery.100percent.bolt" }
        switch battery.percent {
        case 88...: return "battery.100percent"
        case 63...: return "battery.75percent"
        case 38...: return "battery.50percent"
        case 13...: return "battery.25percent"
        default: return "battery.0percent"
        }
    }
}

/// A menu of polling rates. If the mouse holds a value that is not on the
/// list, that is shown too rather than pretending it is one of them
private struct RatePicker: View {
    @EnvironmentObject private var model: MouseModel
    let title: String
    let rates: [Int]
    let current: Int?
    let code: UInt8
    let choose: (Int) -> Void

    private static let unknown = 0

    var body: some View {
        Picker(title, selection: Binding(get: { current ?? Self.unknown }, set: { if $0 != Self.unknown { choose($0) } })) {
            if current == nil {
                Text("Unknown (code \(code))").tag(Self.unknown)
            }
            ForEach(rates.reversed(), id: \.self) { hertz in
                Text(verbatim: "\(hertz) Hz").tag(hertz)
            }
        }
        .disabled(!model.canWrite)
    }
}
