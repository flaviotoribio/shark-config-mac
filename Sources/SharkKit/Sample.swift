import Foundation

/// Reports read from a real Attack Shark R1 (firmware 1.07), used by the unit tests and the app's demo mode
public enum Sample {
    public static let hex: [ReportKey: String] = [
        .version: "0b 08 01 07 00 00 00 00",
        .polling: "06 09 01 01 fe 00 00 00 00",
        .lighting: "05 0f 01 70 03 a8 00 ff 00 01 04 02 1f 00 00",
        .dpi: """
            04 38 01 00 01 3f 20 20 12 25 38 4b 75 d3 00 00 00 00 00 00 00 00 00 00 04 ff 00 00 00 ff 00 \
            00 00 ff ff ff 00 00 ff ff ff 00 ff ff 40 00 ff ff ff 02 0f bb 00 00 00 00
            """,
        .buttons: """
            08 3b 01 02 00 00 03 00 00 04 00 00 0d 00 00 3c 00 00 00 00 00 06 00 00 05 00 00 00 00 00 00 \
            00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 09 00 00 0a 00 00 00 70
            """,
        .combined: """
            0a 80 01 01 fe 00 01 3f 20 20 12 25 38 4b 75 d3 00 00 00 00 00 00 00 00 00 00 04 ff 00 00 00 \
            ff 00 00 00 ff ff ff 00 00 ff ff ff 00 ff ff 40 00 ff ff ff 02 00 bb 0f 70 03 a8 00 ff 00 01 \
            04 1f 02 02 00 00 03 00 00 04 00 00 0d 00 00 3c 00 00 00 00 00 06 00 00 05 00 00 00 00 00 00 \
            00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 09 00 00 0a 00 00 70 00 00 00 00 \
            00 00 00 00
            """,
        .profiles: "0c 0a 01 fe 05 fa 00 00 00 00",
    ]

    public static var reports: RawReports { hex.mapValues(bytes(fromHex:)) }

    /// Battery event as captured while charging over USB at full charge
    public static let batteryEvent: [UInt8] = [0x10, 0x40, 0x03, 0x0a]

    public static let deviceName = "R1mouse"

    public static let details = DeviceDetails(
        productName: deviceName,
        manufacturer: "Beken",
        vendorID: MouseUSB.vendorID,
        productID: model.wiredProductID,
        transport: "USB",
        usagePage: MouseUSB.configUsagePage,
        usage: MouseUSB.configUsage
    )

    /// The model the sample was captured from
    public static let model = KnownModel.with(id: batteryEvent[0])!
}
