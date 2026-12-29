import Foundation
import IOKit

/// Whether this Mac has a keyboard or mouse of its own. A Mac mini used only through a display Mac
/// may have neither, and then the display Mac hands its own over without a click first.
enum OwnInput {
    /// How real keyboards and mice are attached. Others on the list aren't for typing or pointing:
    /// a Mac's power button counts as a keyboard, and some apps add virtual ones.
    private static let transports: Set<String> = ["USB", "Bluetooth", "Bluetooth Low Energy", "BluetoothLowEnergy", "SPI", "FIFO", "I2C"]

    struct Device: Equatable {
        var name: String
        var transport: String?
        /// Usage page and usage: 1 and 6 for a keyboard, say.
        var usages: [[Int]]

        var isKeyboardOrMouse: Bool {
            guard let transport, OwnInput.transports.contains(transport) else { return false }
            // Generic Desktop: pointer, mouse, keyboard, keypad.
            return usages.contains { $0.count == 2 && $0[0] == 1 && [1, 2, 6, 7].contains($0[1]) }
        }
    }

    /// A MacBook always has its own, even with the lid closed.
    static func isMissing(kind: String, devices: [Device]) -> Bool {
        !kind.hasPrefix("MacBook") && !devices.contains(where: \.isKeyboardOrMouse)
    }

    /// Read from IOKit's registry, which needs no permission: nothing is opened or listened to.
    static func devices() -> [Device] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOHIDDevice"), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var found: [Device] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            func property(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            let pairs = property("DeviceUsagePairs") as? [[String: Int]] ?? []
            found.append(Device(name: property("Product") as? String ?? "?", transport: property("Transport") as? String,
                                usages: pairs.compactMap { pair in
                                    guard let page = pair["DeviceUsagePage"], let usage = pair["DeviceUsage"] else { return nil }
                                    return [page, usage]
                                }))
        }
        return found
    }
}
