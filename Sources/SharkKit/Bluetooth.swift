import Foundation

/// Over Bluetooth a mouse has no feature reports. A settings report is written to it whole, and
/// a request is answered by a notification that starts with the request's first byte
enum BluetoothFrame {
    static let versionRequest: [UInt8] = [0xa1, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]
    /// Answered with the settings of the profile in use, in one block
    static let settingsRequest: [UInt8] = [0xa0, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]
    /// Whether a report is one this app sends over Bluetooth, whole
    static func isWritable(_ report: [UInt8]) -> Bool {
        writableReports.contains { key in
            let spec = ReadSpec.spec(for: key)
            return report.first == spec.id && report.count == spec.length
        }
    }

    static let requests = [versionRequest, settingsRequest]

    /// The polling rate is never set over Bluetooth. Nothing is known to return the profiles
    /// or a macro there, so those are not written either
    static let writableReports: Set<ReportKey> = [.dpi, .lighting, .buttons]

    /// The version report a mouse would return by cable
    static func versionReport(from answer: [UInt8]) -> [UInt8]? {
        guard answer.count >= 3, answer[0] == versionRequest[0] else { return nil }
        return [ReadSpec.version.id, UInt8(ReadSpec.version.length), answer[1], answer[2], 0x00, 0x00, 0x00, 0x00]
    }

    /// The settings reports held in the block. It is the combined report without its length
    /// and profile bytes, cut off after the low byte of the buttons' checksum
    static func reports(fromSettings block: [UInt8], profile: Int) -> RawReports {
        let header = [ReadSpec.combined.id, UInt8(ReadSpec.combined.length), UInt8(profile)]
        let length = ReadSpec.combined.length
        guard block.first == settingsRequest[0], block.count > 1, header.count + block.count - 1 <= length else { return [:] }
        let combined = header + block.dropFirst()
        let padded = combined + [UInt8](repeating: 0, count: length - combined.count)
        return CombinedReport.parts(of: CombinedReport.completingButtonChecksum(in: padded))
    }
}

/// What a Bluetooth device says it is in its PnP ID
struct BluetoothIdentity: Equatable {
    let vendorID: Int
    let productID: Int
    let release: Int

    /// `<source> <vendor> <product> <release>`, each number low byte first
    init?(pnpID d: [UInt8]) {
        guard d.count >= 7 else { return nil }
        vendorID = Int(d[1]) | Int(d[2]) << 8
        productID = Int(d[3]) | Int(d[4]) << 8
        release = Int(d[5]) | Int(d[6]) << 8
    }

    var model: KnownModel? {
        vendorID == MouseBluetooth.vendorID ? KnownModel.with(bluetoothProductID: productID) : nil
    }
}
