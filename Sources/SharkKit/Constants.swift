import Foundation

public enum MouseBluetooth {
    /// The vendor ID these mice give over Bluetooth
    public static let vendorID = 0x045e
    static let settingsService = "FEE0"
    /// Settings reports and requests are written here
    static let writeCharacteristic = "FEE3"
    /// Events and answers arrive here. Nothing sent is acted on until it is subscribed to
    static let notifyCharacteristic = "FEE4"
    static let deviceInformationService = "180A"
    static let pnpIDCharacteristic = "2A50"
    static let manufacturerCharacteristic = "2A29"
    static let modelNumberCharacteristic = "2A24"
    static let batteryService = "180F"
    static let batteryLevelCharacteristic = "2A19"
    /// The services whose characteristics are looked at. A mouse may also offer a firmware
    /// update service, which is listed by name and never opened
    static let openedServices = [settingsService, deviceInformationService, batteryService]
}

/// What every model has in common on USB
public enum MouseUSB {
    public static let vendorID = 0x1d57
    /// The 2.4G dongle, shared by every model
    public static let dongleProductID = 0xfa60

    /// The configuration interface is the one whose primary usage is 1/0x80
    public static let configUsagePage = 0x01
    public static let configUsage = 0x80

    public static let handshakeReport: UInt8 = 0xa0
    public static let eventReport: UInt8 = 0x03
    /// Report 0x10 switches the mouse into its firmware bootloader. Never touch it
    public static let bootloaderReport: UInt8 = 0x10
    /// Reports that must never be requested, read or sent
    /// 0x10 and 0x07 may enter bootloader mode and changes its enumeration
    public static let forbiddenReports: Set<UInt8> = [0x07, bootloaderReport]
}

public func hexString(_ bytes: [UInt8]) -> String {
    bytes.map { String(format: "%02x", $0) }.joined(separator: " ")
}

public func bytes(fromHex text: String) -> [UInt8] {
    text.split(whereSeparator: \.isWhitespace).compactMap { UInt8($0, radix: 16) }
}

public struct RGB: Equatable, Sendable {
    public let r: UInt8
    public let g: UInt8
    public let b: UInt8
    public init(r: UInt8, g: UInt8, b: UInt8) {
        self.r = r
        self.g = g
        self.b = b
    }
    public var hex: String { String(format: "#%02X%02X%02X", r, g, b) }
}

/// The checksum that ends the DPI, lighting and button reports: a big-endian
/// 16-bit sum of every byte from index 3 up to the checksum itself
enum Checksum {
    static let firstSummedIndex = 3

    static func value(of report: [UInt8], endingAt index: Int) -> UInt16 {
        report[firstSummedIndex..<index].reduce(0) { $0 &+ UInt16($1) }
    }

    static func matches(_ report: [UInt8], at index: Int) -> Bool {
        guard report.count >= index + 2 else { return false }
        return value(of: report, endingAt: index) == UInt16(report[index]) << 8 | UInt16(report[index + 1])
    }

    static func write(into report: inout [UInt8], at index: Int) {
        let sum = value(of: report, endingAt: index)
        report[index] = UInt8(sum >> 8)
        report[index + 1] = UInt8(sum & 0xff)
    }
}
