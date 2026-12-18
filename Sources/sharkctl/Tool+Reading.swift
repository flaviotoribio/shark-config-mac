import Foundation
import SharkKit

extension Tool {
    func printRaw() {
        for spec in ReadSpec.all {
            guard let bytes = raw[spec.key] else { continue }
            let note = assumed.contains(spec.key) ? ", not returned by the mouse: defaults" : ""
            print("\(spec.key.rawValue) (report \(String(format: "%02x", spec.id))\(note))")
            print(hexString(bytes), terminator: "\n\n")
        }
    }

    func printSettings() {
        let settings = MouseSettings(raw: raw, model: model)
        printRow("Device", "\(model.displayName) (\(mouse.isWired ? "USB cable" : "2.4G dongle"))")
        printRow("Firmware", mouse.firmware(from: settings)?.text ?? "?")
        device.printBattery()
        settings.polling.map(printPolling)
        settings.dpi.map(printDPI)
        settings.sensor.map(printSensor)
        settings.lighting.map(printLighting)
        settings.buttons.map(printButtons)
        if let profiles = settings.profiles { printRow("Profile", "\(profiles.current) of \(profiles.count)") }
        let missing = ReadSpec.settings.map(\.key).filter { assumed.contains($0) && ($0 != .buttons || model.readsButtons) }
        if !missing.isEmpty {
            let names = missing.map(\.rawValue).joined(separator: ", ")
            printError("Not returned by the mouse, shown as the model's defaults: \(names).")
        }
    }

    private func printPolling(_ polling: Polling) {
        printRow("Polling rate", polling.hertz.map { "\($0) Hz" } ?? "code \(polling.code)")
        if let receiver = polling.receiverHertz { printRow("With receiver", "\(receiver) Hz") }
    }

    private func printDPI(_ dpi: DPISettings) {
        print("DPI stages\(checksumWarning(dpi.checksumOK))")
        for (index, stage) in dpi.stages.enumerated() where stage.isEnabled {
            let value = stage.dpi.map(String.init) ?? "?"
            let padding = String(repeating: " ", count: max(0, 6 - value.count))
            let mark = index == dpi.activeStage ? "  <- in use" : ""
            print("  \(index + 1)  \(padding)\(value)  \(stage.color.hex)\(mark)")
        }
    }

    private func printSensor(_ sensor: SensorOptions) {
        printRow("Ripple control", onOff(sensor.rippleControl))
        printRow("Angle snap", onOff(sensor.angleSnap))
        if let motionSync = sensor.motionSync { printRow("Motion sync", onOff(motionSync)) }
        if let liftOff = sensor.liftOffDistance { printRow("Lift-off", liftOff.label) }
    }

    private func printLighting(_ lighting: Lighting) {
        let details = [
            lighting.modeName,
            lighting.color.hex,
            "brightness \(lighting.brightness)/8",
            "speed \(lighting.speed)/8",
        ]
        printRow("Lighting", details.joined(separator: ", ") + checksumWarning(lighting.checksumOK))
        printRow("Sleep after", "\(lighting.sleepSeconds) s")
        printRow("Deep sleep", "\(lighting.deepSleepMinutes) min")
        printRow("Key response", "\(lighting.debounceMilliseconds) ms")
    }

    private func printButtons(_ buttons: ButtonSettings) {
        print("Buttons\(checksumWarning(buttons.checksumOK))")
        for control in model.buttonLayout.controls {
            let name = "\(control.slot)  \(control.name)".padding(toLength: 24, withPad: " ", startingAt: 0)
            print("  \(name) \(buttons.binding(forSlot: control.slot)?.name ?? "?")")
        }
    }

    private func checksumWarning(_ isOK: Bool) -> String { isOK ? "" : "   [checksum mismatch]" }
}
