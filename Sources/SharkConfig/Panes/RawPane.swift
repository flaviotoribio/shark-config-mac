import AppKit
import SharkKit
import SwiftUI

struct RawPane: View {
    @EnvironmentObject private var model: MouseModel

    var body: some View {
        ForEach(reports, id: \.title) { report in
            Section(report.title) {
                Text(hexString(report.bytes))
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        Section {
            Button("Copy Raw Data") { copy() }
        }
    }

    private var reports: [(title: String, bytes: [UInt8])] {
        ReadSpec.all.compactMap { spec in
            guard let bytes = model.raw?[spec.key] else { return nil }
            var title = String(format: "%@ · report %02X · %d bytes", spec.key.rawValue.capitalized, spec.id, bytes.count)
            // Defaults standing in for a report are not what the mouse holds
            if model.assumed.contains(spec.key) { title += " · not returned by the mouse" }
            return (title, bytes)
        }
    }

    private func copy() {
        let firmware = model.settings?.version?.text ?? "unknown"
        let header = "\(model.modelName), firmware \(firmware), \(model.isWired ? "USB cable" : "2.4G dongle")"
        let text = [header] + reports.map { "\($0.title)\n\(hexString($0.bytes))" }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text.joined(separator: "\n\n"), forType: .string)
    }
}
