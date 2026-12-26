import Foundation
import CoreFoundation
import IOKit

struct DeviceCharge: Encodable, Equatable {
    let name: String
    let level: String

    static func percent(_ value: Any?) -> String? {
        if let n = value as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
        guard let raw = (value as? String) ?? (value as? NSNumber)?.stringValue else { return nil }
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.last == "%" { text.removeLast() }
        guard let n = Int(text.trimmingCharacters(in: .whitespaces)), (0...100).contains(n) else { return nil }
        return "\(n)%"
    }

    static func bluetooth(_ report: [String: [[String: Any]]]) -> [Self] {
        let sections = report["SPBluetoothDataType"] ?? []
        var result: [Self] = []
        for section in sections {
            guard let connected = section["device_connected"] as? [[String: [String: Any]]] else { continue }
            for device in connected {
                for (name, info) in device {
                    let labels = [("Left", L10n.text("L")), ("Right", L10n.text("R")), ("Case", L10n.text("Case"))]
                    let parts = labels.compactMap { key, label in
                        percent(info["device_batteryLevel" + key]).map { label + " " + $0 }
                    }
                    let single = percent(info["device_batteryLevelMain"]) ?? percent(info["device_batteryLevel"])
                    let level = parts.isEmpty ? single ?? L10n.text("No data") : parts.joined(separator: " · ")
                    result.append(Self(name: name, level: level))
                }
            }
        }
        return result.sorted { $0.name < $1.name }
    }

    // Some Bluetooth mice expose their charge only through the HID registry.
    static func includingHID(_ readings: [Self]) -> [Self] {
        // Magic Mouse publishes BatteryPercent on a separate event service.
        ["AppleDeviceManagementHIDEventService", "IOHIDDevice"].reduce(readings) {
            includingHID($0, service: $1)
        }
    }

    private static func includingHID(_ readings: [Self], service: String) -> [Self] {
        var result = readings
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(service), &iterator) == KERN_SUCCESS
        else { return readings }
        defer { IOObjectRelease(iterator) }
        while true {
            let item = IOIteratorNext(iterator)
            guard item != 0 else { break }
            defer { IOObjectRelease(item) }
            func property(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(item, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            guard let level = percent(property("BatteryPercent")),
                  let transport = property("Transport") as? String, transport.hasPrefix("Bluetooth"),
                  let name = property("Product") as? String else { continue }
            merge(Self(name: name, level: level), into: &result)
        }
        return result
    }

    static func merge(_ charge: Self, into result: inout [Self]) {
        if let index = result.firstIndex(where: { $0.name == charge.name }) {
            if result[index].level == L10n.text("No data") { result[index] = charge }
        } else { result.append(charge) }
    }

    static func phone(text: String, age: TimeInterval) -> Self? {
        guard age >= 0, age < 86400, let value = percent(text) else { return nil }
        let minutes = Int(age / 60)
        let when: String
        switch minutes {
        case 0: when = L10n.text("just now")
        case 1..<60: when = L10n.text("%@ min ago", minutes.formatted())
        default: when = L10n.text("%@ hr ago", (minutes / 60).formatted())
        }
        return Self(name: "iPhone · " + when, level: value)
    }

    static func readPhone() -> Self? {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/iCloud~is~workflow~my~workflows/Documents/HealthMonitor.txt")
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true, (values.fileSize ?? 100) <= 64,
              let date = values.contentModificationDate, let text = try? String(contentsOf: url, encoding: .utf8)
        else { return nil }
        return phone(text: text, age: -date.timeIntervalSinceNow)
    }
}
