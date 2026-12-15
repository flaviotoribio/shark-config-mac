import Foundation
import IOKit
import IOKit.usb.IOUSBLib

/// Asks macOS to detach and attach a USB device again, as if its cable had been replugged
enum USBReconnect {
    private typealias DeviceInterface = UnsafeMutablePointer<UnsafeMutablePointer<IOUSBDeviceInterface187>?>
    private typealias PlugIn = UnsafeMutablePointer<UnsafeMutablePointer<IOCFPlugInInterface>?>

    // IOKit declares these identifiers as C macros, which Swift cannot see
    private static let deviceUserClientType = uuid("9DC7B780-9EC0-11D4-A54F-000A27052861")
    private static let plugInInterface = uuid("C244E858-109C-11D4-91D4-0050E4C6426F")
    private static let deviceInterface187 = uuid("3C9EE1EB-2402-11B2-8E7E-000A27801E86")

    private static func uuid(_ text: String) -> CFUUID {
        CFUUIDCreateFromString(kCFAllocatorDefault, text as CFString)
    }

    /// Returns `kIOReturnNoDevice` if no such device is connected
    static func reconnect(vendorID: Int, productID: Int) -> IOReturn {
        let service = findDevice(vendorID: vendorID, productID: productID)
        guard service != IO_OBJECT_NULL else { return kIOReturnNoDevice }
        defer { IOObjectRelease(service) }

        guard let device = openInterface(of: service) else { return kIOReturnError }
        defer { _ = device.pointee?.pointee.Release(device) }

        // Re-enumeration can work even when another program holds the device open
        _ = device.pointee?.pointee.USBDeviceOpen(device)
        defer { _ = device.pointee?.pointee.USBDeviceClose(device) }
        return device.pointee?.pointee.USBDeviceReEnumerate(device, 0) ?? kIOReturnError
    }

    private static func findDevice(vendorID: Int, productID: Int) -> io_service_t {
        guard let matching = IOServiceMatching("IOUSBHostDevice") as NSMutableDictionary? else {
            return IO_OBJECT_NULL
        }
        matching["idVendor"] = vendorID
        matching["idProduct"] = productID
        return IOServiceGetMatchingService(kIOMainPortDefault, matching)
    }

    private static func openInterface(of service: io_service_t) -> DeviceInterface? {
        var plugIn: PlugIn?
        var score: Int32 = 0
        let result = IOCreatePlugInInterfaceForService(service, deviceUserClientType, plugInInterface, &plugIn, &score)
        guard result == KERN_SUCCESS, let plugIn else { return nil }
        defer { _ = plugIn.pointee?.pointee.Release(plugIn) }

        var device: DeviceInterface?
        _ = withUnsafeMutablePointer(to: &device) { pointer in
            pointer.withMemoryRebound(to: LPVOID?.self, capacity: 1) { reference in
                plugIn.pointee?.pointee.QueryInterface(plugIn, CFUUIDGetUUIDBytes(deviceInterface187), reference)
            }
        }
        return device
    }
}
