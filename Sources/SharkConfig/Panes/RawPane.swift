import SharkKit
import SwiftUI

struct RawPane: View {
    @EnvironmentObject private var model: MouseModel

    var body: some View {
        ForEach(ReadSpec.all, id: \.id) { spec in
            if let bytes = model.raw?[spec.key] {
                Section(String(format: "%@ · report %02X · %d bytes", spec.key.rawValue.capitalized, spec.id, bytes.count)) {
                    Text(hexString(bytes))
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}
