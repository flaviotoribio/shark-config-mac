import Foundation
import SharkKit

extension Tool {
    func printRaw() {
        for spec in ReadSpec.all {
            guard let bytes = raw[spec.key] else { continue }
            printRow(spec.key.rawValue, hexString(bytes))
        }
        warnAboutDefaults()
    }

    func printSettings() {
        let settings = MouseSettings(raw: raw, model: model)
        printRow("Device", model.displayName)
        printRow("Connection", mouse.transport.name)
        printRow("ID", mouse.details.shortID)
        printRow("Firmware", mouse.firmware(from: settings)?.text ?? "unknown")
        device.printBattery()
        settings.polling.map(printPolling)
        settings.dpi.map(printDPI)
        settings.sensor.map(printSensor)
        settings.lighting.map(printLighting)
        settings.buttons.map(printButtons)
        if let profiles = settings.profiles { printRow("Profile", "\(profiles.current) of \(profiles.count)") }
        warnAboutDefaults()
        let mismatched = [
            ("DPI", settings.dpi?.checksumOK), ("lighting", settings.lighting?.checksumOK), ("buttons", settings.buttons?.checksumOK),
        ].filter { $0.1 == false }.map(\.0)
        if !mismatched.isEmpty { printError("Checksum mismatch in the report for: \(mismatched.joined(separator: ", ")).") }
    }

    private func warnAboutDefaults() {
        let missing = ReadSpec.settings.map(\.key).filter { assumed.contains($0) && ($0 != .buttons || model.readsButtons) }
        guard !missing.isEmpty else { return }
        printError("Not returned by the mouse, shown as the model's defaults: \(missing.map(\.rawValue).joined(separator: ", ")).")
    }

    private func printPolling(_ polling: Polling) {
        printRow("Polling rate", polling.hertz.map { "\($0) Hz" } ?? "code \(polling.code)")
        if let receiver = polling.receiverHertz { printRow("Polling rate with receiver", "\(receiver) Hz") }
    }

    private func printDPI(_ dpi: DPISettings) {
        printHeader("DPI stages")
        for (index, stage) in dpi.stages.enumerated() where stage.isEnabled {
            let fields = [stage.dpi.map(String.init) ?? "unknown", stage.color.hex] + (index == dpi.activeStage ? ["selected"] : [])
            print(Output.entry(String(index + 1), fields))
        }
    }

    private func printSensor(_ sensor: SensorOptions) {
        printRow("Ripple control", onOff(sensor.rippleControl))
        printRow("Angle snap", onOff(sensor.angleSnap))
        if let motionSync = sensor.motionSync { printRow("Motion sync", onOff(motionSync)) }
        if let liftOff = sensor.liftOffDistance { printRow("Lift-off distance", liftOff.label) }
    }

    private func printLighting(_ lighting: Lighting) {
        printRow("Lighting", lighting.modeName)
        printRow("Lighting color", lighting.color.hex)
        printRow("Lighting brightness", "\(lighting.brightness) of 8")
        printRow("Lighting speed", "\(lighting.speed) of 8")
        printRow("Sleep after", "\(lighting.sleepSeconds) s")
        printRow("Deep sleep", "\(lighting.deepSleepMinutes) min")
        printRow("Key response", "\(lighting.debounceMilliseconds) ms")
    }

    private func printButtons(_ buttons: ButtonSettings) {
        printHeader("Buttons")
        for control in model.buttonLayout.controls {
            printEntry(String(control.slot), control.name, buttons.binding(forSlot: control.slot)?.name ?? "unknown")
        }
    }
}
