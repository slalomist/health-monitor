import Foundation
import IOKit

enum Temperature {
    // M4 CPU keys, verified on Mac16,13. See README for the origins of the key map.
    private static let keys = ["Te05", "Te0S", "Te09", "Te0H",
                               "Tp01", "Tp05", "Tp09", "Tp0D", "Tp0V", "Tp0Y", "Tp0b", "Tp0e"]
    private static let isM4: Bool = {
        var brand = [CChar](repeating: 0, count: 128)
        var size = brand.count
        guard sysctlbyname("machdep.cpu.brand_string", &brand, &size, nil, 0) == 0 else { return false }
        let name = String(decoding: brand.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return name == "Apple M4" || name.hasPrefix("Apple M4 ")
    }()

    static func hottestCore() -> Double? {
        guard isM4 else { return nil }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var connection: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return nil }
        defer { IOServiceClose(connection) }

        return keys.compactMap { name -> Double? in
            let key = name.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            guard let info = request(connection, key: key, command: .keyInfo) else { return nil }
            let length = info.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 28, as: UInt32.self) }
            guard length == MemoryLayout<Float>.size,
                  info.withUnsafeBytes({ $0.loadUnaligned(fromByteOffset: 32, as: UInt32.self) }) == 0x666c7420,
                  let reply = request(connection, key: key, command: .read, length: length)
            else { return nil }
            let value = reply.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 48, as: Float.self) }
            // Reject invalid sensor data. This range is a read validation, not a safety threshold.
            return (0...150).contains(value) && value != 40 ? Double(value) : nil
        }.max()
    }

    private enum Command: UInt8 {
        case keyInfo = 9
        case read = 5
    }

    // AppleSMC's private 80-byte message. Only key metadata and byte reads are sent.
    private static func request(_ connection: io_connect_t, key: UInt32,
                                command: Command, length: UInt32 = 0) -> [UInt8]? {
        var input = [UInt8](repeating: 0, count: 80)
        var output = input
        input.withUnsafeMutableBytes {
            $0.storeBytes(of: key, toByteOffset: 0, as: UInt32.self)
            $0.storeBytes(of: length, toByteOffset: 28, as: UInt32.self)
            $0[42] = command.rawValue
        }
        var size = output.count
        let result = IOConnectCallStructMethod(connection, 2, &input, input.count, &output, &size)
        return result == KERN_SUCCESS && size == output.count && output[40] == 0 ? output : nil
    }
}
