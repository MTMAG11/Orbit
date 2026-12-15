import Foundation
import IOKit.hid

/// GameController does not say how a pad is connected, so this asks IOKit.
enum ControllerTransport {
    static func connection(productCategory: String, name: String) -> String? {
        let text = "\(productCategory) \(name)".lowercased()
        let vendor: Int
        if text.contains("dualsense") || text.contains("dualshock") {
            vendor = 0x054C
        } else if text.contains("switch") || text.contains("pro controller") || text.contains("joy-con") {
            vendor = 0x057E
        } else if text.contains("xbox") {
            vendor = 0x045E
        } else {
            return nil
        }

        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: vendor] as CFDictionary)
        let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
        let transports = Set(devices.compactMap { IOHIDDeviceGetProperty($0, kIOHIDTransportKey as CFString) as? String })

        // Two pads of one make on different links cannot be told apart.
        guard transports.count == 1, let transport = transports.first else { return nil }
        return transport.lowercased().contains("bluetooth") ? "Bluetooth" : transport
    }
}
