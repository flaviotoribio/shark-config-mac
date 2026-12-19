import CryptoKit
import Foundation
import IOKit
import IOKit.hid

/// What a mouse connected over Bluetooth says about itself, for diagnostics
public struct BluetoothDetails: Equatable, Sendable, Codable {
    /// The identifier macOS gives the device on this Mac
    public var identifier: String
    public var pnpID: [UInt8] = []
    public var modelNumber: String?
    /// In dBm, as measured when the mouse was found
    public var signalStrength: Int?
    public var largestWrite: Int?
    /// Every service found; the ones this app looks into list their characteristics
    public var services: [String] = []
    /// From the standard battery service, read once when the mouse was found
    public var batteryLevel: Int?
}

/// What macOS reports about a device, for diagnostics
public struct DeviceDetails: Equatable, Sendable, Codable {
    public var productName: String?
    public var manufacturer: String?
    public var serialNumber: String?
    public var vendorID: Int
    public var productID: Int
    /// The USB device release number, in binary-coded decimal
    public var deviceRelease: Int?
    public var transport: String?
    public var locationID: Int?
    public var usagePage: Int?
    public var usage: Int?
    public var maxInputReportSize: Int?
    public var maxOutputReportSize: Int?
    public var maxFeatureReportSize: Int?
    public var registryEntryID: UInt64?
    public var registryPath: String?
    /// The HID report descriptor of this interface, for the debug log
    public var reportDescriptor: [UInt8]?
    public var bluetooth: BluetoothDetails?

    public var isDongle: Bool { productID == MouseUSB.dongleProductID }
    /// A short name for this mouse that stays the same on this Mac. The mice carry no serial
    /// number, so over Bluetooth it comes from the identifier macOS keeps for the device, and
    /// on USB from the port it is plugged into
    public var shortID: String {
        let source = bluetooth?.identifier ?? "usb:\(vendorID):\(productID):\(locationID ?? 0)"
        let digest = SHA256.hash(data: Data(source.utf8))
        return digest.prefix(3).map { String(format: "%02x", $0) }.joined()
    }

    public var kind: String { bluetooth != nil ? "Bluetooth Device" : isDongle ? "2.4G Dongle" : "USB Device" }

    public init(
        productName: String? = nil,
        manufacturer: String? = nil,
        serialNumber: String? = nil,
        vendorID: Int,
        productID: Int,
        deviceRelease: Int? = nil,
        transport: String? = nil,
        locationID: Int? = nil,
        usagePage: Int? = nil,
        usage: Int? = nil,
        maxInputReportSize: Int? = nil,
        maxOutputReportSize: Int? = nil,
        maxFeatureReportSize: Int? = nil,
        registryEntryID: UInt64? = nil,
        registryPath: String? = nil,
        reportDescriptor: [UInt8]? = nil,
        bluetooth: BluetoothDetails? = nil
    ) {
        self.bluetooth = bluetooth
        self.reportDescriptor = reportDescriptor
        self.productName = productName
        self.manufacturer = manufacturer
        self.serialNumber = serialNumber
        self.vendorID = vendorID
        self.productID = productID
        self.deviceRelease = deviceRelease
        self.transport = transport
        self.locationID = locationID
        self.usagePage = usagePage
        self.usage = usage
        self.maxInputReportSize = maxInputReportSize
        self.maxOutputReportSize = maxOutputReportSize
        self.maxFeatureReportSize = maxFeatureReportSize
        self.registryEntryID = registryEntryID
        self.registryPath = registryPath
    }

    init(device: IOHIDDevice) {
        func text(_ key: String) -> String? {
            let value = IOHIDDeviceGetProperty(device, key as CFString) as? String
            return value.flatMap { $0.isEmpty ? nil : $0 }
        }
        func number(_ key: String) -> Int? { IOHIDDeviceGetProperty(device, key as CFString) as? Int }

        productName = text(kIOHIDProductKey)
        manufacturer = text(kIOHIDManufacturerKey)
        serialNumber = text(kIOHIDSerialNumberKey)
        reportDescriptor = (IOHIDDeviceGetProperty(device, kIOHIDReportDescriptorKey as CFString) as? Data).map(Array.init)
        vendorID = number(kIOHIDVendorIDKey) ?? 0
        productID = number(kIOHIDProductIDKey) ?? 0
        deviceRelease = number(kIOHIDVersionNumberKey)
        transport = text(kIOHIDTransportKey)
        locationID = number(kIOHIDLocationIDKey)
        usagePage = number(kIOHIDPrimaryUsagePageKey)
        usage = number(kIOHIDPrimaryUsageKey)
        maxInputReportSize = number(kIOHIDMaxInputReportSizeKey)
        maxOutputReportSize = number(kIOHIDMaxOutputReportSizeKey)
        maxFeatureReportSize = number(kIOHIDMaxFeatureReportSizeKey)

        let service = IOHIDDeviceGetService(device)
        guard service != MACH_PORT_NULL else { return }
        var entryID: UInt64 = 0
        if IORegistryEntryGetRegistryEntryID(service, &entryID) == KERN_SUCCESS { registryEntryID = entryID }
        var path = [CChar](repeating: 0, count: 512)
        if IORegistryEntryGetPath(service, kIOServicePlane, &path) == KERN_SUCCESS { registryPath = String(cString: path) }
    }

    /// Every HID interface of every device from this vendor that is plugged in, including the
    /// ones this app does not use. Nothing is opened or sent
    public static func interfaces(vendorID: Int = MouseUSB.vendorID) -> [DeviceDetails] {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: vendorID] as CFDictionary)
        let devices = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? []
        return devices.map(DeviceDetails.init(device:)).sorted {
            ($0.productID, $0.usagePage ?? 0, $0.usage ?? 0) < ($1.productID, $1.usagePage ?? 0, $1.usage ?? 0)
        }
    }

    /// Label and value for every detail macOS reported, in display order
    public var rows: [(label: String, value: String)] {
        func hex(_ value: Int, digits: Int) -> String { String(format: "0x%0\(digits)x", value) }
        var rows: [(String, String)] = []
        func add(_ label: String, _ value: String?) {
            if let value { rows.append((label, value)) }
        }

        add("Product Name", productName)
        add("Manufacturer", manufacturer)
        add("Serial Number", serialNumber)
        add("Vendor ID", hex(vendorID, digits: 4))
        add("Product ID", hex(productID, digits: 4))
        add("Device Release", deviceRelease.map { String(format: "%x.%02x", $0 >> 8, $0 & 0xff) })
        add("Transport", transport)
        add("Location ID", locationID.map { hex($0, digits: 8) })
        if let usagePage, let usage { add("Usage Page / Usage", "\(hex(usagePage, digits: 2)) / \(hex(usage, digits: 2))") }
        if let maxInputReportSize, let maxOutputReportSize, let maxFeatureReportSize {
            add("Largest Reports", "input \(maxInputReportSize), output \(maxOutputReportSize), feature \(maxFeatureReportSize) bytes")
        }
        add("Registry ID", registryEntryID.map { String(format: "0x%llx", $0) })
        add("Registry Path", registryPath)
        if let bluetooth {
            add("Identifier", bluetooth.identifier)
            add("PnP ID", bluetooth.pnpID.isEmpty ? nil : hexString(bluetooth.pnpID))
            add("Model Number", bluetooth.modelNumber)
            add("Signal Strength", bluetooth.signalStrength.map { "\($0) dBm" })
            add("Largest Write", bluetooth.largestWrite.map { "\($0) bytes" })
            add("Battery Service", bluetooth.batteryLevel.map { "\($0)%" })
            add("Services", bluetooth.services.isEmpty ? nil : bluetooth.services.joined(separator: "\n"))
        }
        return rows
    }
}
