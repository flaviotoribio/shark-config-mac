import AppKit
import SharkKit
import SwiftUI

struct DevicePane: View {
    @EnvironmentObject private var model: MouseModel
    let settings: MouseSettings

    var body: some View {
        Section("Mouse") {
            ForEach(mouseRows, id: \.label) { DetailRow(label: $0.label, value: $0.value) }
        }
        if let details = model.deviceDetails {
            Section(details.isDongle ? "2.4G Dongle" : "USB Device") {
                ForEach(details.rows, id: \.label) { DetailRow(label: $0.label, value: $0.value) }
            }
        }
        ForEach(Array(model.otherDevices.enumerated()), id: \.offset) { _, details in
            Section("Also Connected: \(details.isDongle ? "2.4G Dongle" : "USB Device")") {
                ForEach(details.rows, id: \.label) { DetailRow(label: $0.label, value: $0.value) }
            }
        }
        Section {
            Button("Copy Details") { copy() }
        }
    }

    private var mouseRows: [(label: String, value: String)] {
        var rows = [(label: "Model", value: model.modelName)]
        if let id = model.knownModel?.id ?? model.unknownModelID {
            rows.append(("Model ID", String(format: "0x%02x", id)))
        }
        if let note = model.knownModel?.variantNote { rows.append(("Variant", note)) }
        rows.append(("Connection", model.isWired ? "USB cable" : "2.4G dongle"))
        rows.append(("Firmware", model.firmware?.text ?? "Unknown"))
        if let battery = model.battery {
            rows.append(("Battery", String(format: "%d%%, status 0x%02x", battery.percent, battery.status)))
        }
        return rows
    }

    private func copy() {
        var sections = [("Mouse", mouseRows)]
        if let details = model.deviceDetails { sections.append((details.isDongle ? "2.4G Dongle" : "USB Device", details.rows)) }
        for details in model.otherDevices { sections.append(("Also Connected", details.rows)) }
        let text = sections.map { title, rows in
            ([title] + rows.map { "\($0.label): \($0.value)" }).joined(separator: "\n")
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text.joined(separator: "\n\n"), forType: .string)
    }
}

private struct DetailRow: View {
    let label: String
    let value: String

    var body: some View {
        LabeledContent(label) {
            Text(value)
                .font(.system(.callout, design: .monospaced))
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}
