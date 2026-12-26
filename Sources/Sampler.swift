import Foundation
import IOKit.ps

enum Pressure: String, Encodable {
    case normal = "Норма"
    case elevated = "Повышенная"
    case high = "Высокая"
    case critical = "Критическая"

    var label: String {
        switch self {
        case .normal: L10n.text("Normal")
        case .elevated: L10n.text("Elevated")
        case .high: L10n.text("High")
        case .critical: L10n.text("Critical")
        }
    }

    static var thermal: Pressure? {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: .normal
        case .fair: .elevated
        case .serious: .high
        case .critical: .critical
        @unknown default: nil
        }
    }

    static var memory: Pressure? {
        var level: Int32 = -1
        var size = MemoryLayout.size(ofValue: level)
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else {
            return nil
        }
        switch level {
        case 1: return .normal
        case 2: return .elevated
        case 4: return .critical
        default: return nil
        }
    }
}

struct Snapshot: Encodable {
    struct Storage: Encodable {
        let total: UInt64
        let available: UInt64

        var used: UInt64 { total - available }
        var availablePercent: Double? { MetricMath.ratio(available, of: total) }
    }

    struct Memory: Encodable {
        let total: UInt64
        let used: UInt64
        let compressed: UInt64
    }

    struct Battery: Encodable {
        let charge: Double?
        let onAC: Bool?
        let maximumCapacity: Double?
        let cycles: Int?
        let condition: String?
    }

    struct Network: Encodable {
        let received: Double
        let sent: Double
    }

    struct ProcessLoad: Encodable, Identifiable {
        let id: pid_t
        let name: String
        let percent: Double?
    }

    var devicesSampling = false
    var devices: [DeviceCharge]?
    var phone: DeviceCharge?
    var storage: Storage?
    var memory: Memory?
    var memoryPressure: Pressure?
    var battery: Battery?
    var thermalPressure: Pressure?
    var celsius: Double?
    var cpu: Double?
    var network: Network?
    var processLoads: [ProcessLoad]?
    var cpuSampling = false
    var networkSampling = false
    var processesSampling = false
    var healthSampling = false
}

struct DetailRequest {
    var devicesRevision: Int?
    var networkRevision: Int?
    var processesRevision: Int?
}

private struct ProcessIdentity: Hashable {
    let pid: pid_t
    let startSeconds: UInt64
    let startMicroseconds: UInt64
}

actor Sampler {
    private var session = -1
    private var previousCPU: CounterPair?
    private var previousNetwork: (revision: Int, time: TimeInterval, counters: [String: CounterPair])?
    private var previousProcesses: (revision: Int, time: UInt64, counters: [ProcessIdentity: UInt64])?
    private var slowMetricsTime: TimeInterval?
    private var healthRefreshTime: TimeInterval?
    private var cachedStorage: Snapshot.Storage?
    private var cachedBattery: Snapshot.Battery?
    private var cachedHealth: BatteryHealth?
    private var devicesRevision: Int?
    private var devicesTime: TimeInterval?
    private var devices: [DeviceCharge]?
    private var phone: DeviceCharge?
    private var healthProcess: Process?
    private var healthTimeout: Task<Void, Never>?

    func stop(session closingSession: Int) {
        guard closingSession == session, let process = healthProcess else { return }
        finishHealth(process, result: nil)
    }

    func sample(session newSession: Int, details: DetailRequest) -> Snapshot {
        guard !Task.isCancelled else { return Snapshot() }
        if newSession != session {
            stop(session: session)
            session = newSession
            previousCPU = nil
            previousNetwork = nil
            previousProcesses = nil
        }
        let now = ProcessInfo.processInfo.systemUptime
        if slowMetricsTime == nil || now - (slowMetricsTime ?? now) >= 15 {
            slowMetricsTime = now
            cachedStorage = Self.storage()
            guard !Task.isCancelled else { return Snapshot() }
            phone = DeviceCharge.readPhone()
            cachedBattery = Self.battery(health: cachedHealth)
        }
        let requested = details.devicesRevision != nil && details.devicesRevision != devicesRevision
        let powerDue = now - (healthRefreshTime ?? -3600) >= 3600
        let bluetoothDue = now - (devicesTime ?? -120) >= 120
        // Skip a Bluetooth-only profiler launch during a quick glance.
        if healthProcess == nil && (powerDue || requested || (previousCPU != nil && bluetoothDue)) {
            devicesRevision = details.devicesRevision
            startHealth(power: powerDue, bluetooth: requested || bluetoothDue)
        }
        var snapshot = Snapshot(storage: cachedStorage, memory: Self.memory(),
                                memoryPressure: .memory, battery: cachedBattery,
                                thermalPressure: .thermal, celsius: Temperature.hottestCore())
        snapshot.devicesSampling = healthProcess?.arguments?.contains("SPBluetoothDataType") == true
        snapshot.devices = bluetoothDue ? nil : devices
        snapshot.phone = phone
        snapshot.healthSampling = healthProcess != nil && cachedHealth == nil
        guard !Task.isCancelled else { return Snapshot() }
        let cpu = Self.cpuCounters()
        if let cpu, let previousCPU {
            snapshot.cpu = MetricMath.cpuLoad(cpu, after: previousCPU)
        } else {
            snapshot.cpuSampling = cpu != nil
        }
        previousCPU = cpu
        if let revision = details.networkRevision {
            updateNetwork(&snapshot, revision: revision)
        } else {
            previousNetwork = nil
        }
        if let revision = details.processesRevision {
            updateProcesses(&snapshot, revision: revision)
        } else {
            previousProcesses = nil
        }
        return snapshot
    }

    private func updateNetwork(_ snapshot: inout Snapshot, revision: Int) {
        let now = ProcessInfo.processInfo.systemUptime
        guard let network = Self.networkCounters() else {
            previousNetwork = nil
            return
        }
        guard !network.isEmpty else {
            previousNetwork = nil
            snapshot.network = .init(received: 0, sent: 0)
            return
        }
        if let previous = previousNetwork, previous.revision == revision,
           let rate = MetricMath.networkRate(network, after: previous.counters, seconds: now - previous.time) {
            snapshot.network = .init(received: rate.received, sent: rate.sent)
        } else {
            snapshot.networkSampling = true
        }
        previousNetwork = (revision, now, network)
    }

    private func updateProcesses(_ snapshot: inout Snapshot, revision: Int) {
        let capacity = proc_listallpids(nil, 0)
        guard capacity > 0 else {
            previousProcesses = nil
            return
        }
        // Leave room for processes created between sizing and reading the list.
        var pids = [pid_t](repeating: 0, count: Int(capacity) + 32)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        guard count > 0 else {
            previousProcesses = nil
            return
        }

        // proc_taskinfo CPU counters and mach_absolute_time use the same Mach time units.
        let now = mach_absolute_time()
        let previous = previousProcesses.flatMap { $0.revision == revision ? $0 : nil }
        var counters: [ProcessIdentity: UInt64] = [:]
        var loads: [Snapshot.ProcessLoad] = []
        for pid in pids.prefix(Int(count)) where pid > 0 {
            guard !Task.isCancelled else { return }
            var info = proc_taskallinfo()
            let size = Int32(MemoryLayout.size(ofValue: info))
            guard proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0, &info, size) == size else {
                if previous != nil, let name = Self.processName(pid) {
                    loads.append(.init(id: pid, name: name, percent: nil))
                }
                continue
            }
            let identity = ProcessIdentity(pid: pid, startSeconds: info.pbsd.pbi_start_tvsec,
                                           startMicroseconds: info.pbsd.pbi_start_tvusec)
            let counter = info.ptinfo.pti_total_user + info.ptinfo.pti_total_system
            counters[identity] = counter
            guard previous != nil else { continue }
            let name = withUnsafeBytes(of: info.pbsd.pbi_name) {
                String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
            }
            let command = withUnsafeBytes(of: info.pbsd.pbi_comm) {
                String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
            }
            let percent = previous.flatMap { baseline in
                MetricMath.processLoad(counter, after: baseline.counters[identity], elapsedTicks: now - baseline.time)
            }
            loads.append(.init(id: pid, name: name.isEmpty ? command : name, percent: percent))
        }
        if previous != nil {
            snapshot.processLoads = loads.sorted {
                let left = $0.percent ?? -1
                let right = $1.percent ?? -1
                return left == right ? $0.id < $1.id : left > right
            }
        } else {
            snapshot.processesSampling = true
        }
        previousProcesses = (revision, now, counters)
    }

    private static func processName(_ pid: pid_t) -> String? {
        // macOS may expose a system process's name while restricting its CPU counters.
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        let stride = MemoryLayout.size(ofValue: info)
        var size = stride
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0,
              size == stride, info.kp_proc.p_pid == pid else { return nil }
        return withUnsafeBytes(of: info.kp_proc.p_comm) {
            String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    private static func storage() -> Snapshot.Storage? {
        var stats = statfs()
        guard statfs("/System/Volumes/Data", &stats) == 0 else { return nil }
        let blockSize = UInt64(stats.f_bsize)
        let total = stats.f_blocks * blockSize
        guard total > 0 else { return nil }
        return .init(total: total, available: min(stats.f_bavail * blockSize, total))
    }

    private static func memory() -> Snapshot.Memory? {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: stats) / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let pageSize = UInt64(getpagesize())
        let usedPages = UInt64(stats.internal_page_count) + UInt64(stats.wire_count)
            + UInt64(stats.compressor_page_count)
        let used = (usedPages - min(usedPages, UInt64(stats.purgeable_count))) * pageSize
        let total = ProcessInfo.processInfo.physicalMemory
        return .init(total: total, used: min(used, total),
                     compressed: UInt64(stats.compressor_page_count) * pageSize)
    }

    private static func battery(health: BatteryHealth?) -> Snapshot.Battery? {
        guard let sources = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(sources)?.takeRetainedValue() as? [CFTypeRef] else {
            return nil
        }
        for source in list {
            guard let battery = IOPSGetPowerSourceDescription(sources, source)?.takeUnretainedValue()
                as? [String: Any], battery["Type"] as? String == "InternalBattery" else { continue }
            let charge = battery["Current Capacity"] as? UInt64
            let full = battery["Max Capacity"] as? UInt64
            let percent = charge.flatMap { value in full.flatMap { MetricMath.ratio(value, of: $0) } }
            let onAC = (battery["Power Source State"] as? String).map { $0 == "AC Power" }
            return .init(charge: percent, onAC: onAC, maximumCapacity: health?.maximumCapacity,
                         cycles: health?.cycles, condition: health?.condition)
        }
        return nil
    }

    private static func cpuCounters() -> CounterPair? {
        var load = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: load) / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let (user, system, idle, nice) = load.cpu_ticks
        return CounterPair(first: UInt64(user) + UInt64(system) + UInt64(nice), second: UInt64(idle))
    }

    private static func networkCounters() -> [String: CounterPair]? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, u_int(mib.count), nil, &length, nil, 0) == 0, length > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, u_int(mib.count), &bytes, &length, nil, 0) == 0 else { return nil }
        return bytes.withUnsafeBytes { raw in
            var counters: [String: CounterPair] = [:]
            var offset = 0
            while offset + 4 <= length {
                let messageSize = Int(raw.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
                guard messageSize >= 4, offset + messageSize <= length else { return nil }
                if raw[offset + 3] == RTM_IFINFO2, messageSize >= MemoryLayout<if_msghdr2>.size {
                    let info = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    var name = [CChar](repeating: 0, count: Int(IFNAMSIZ))
                    if info.ifm_flags & (IFF_UP | IFF_RUNNING) == (IFF_UP | IFF_RUNNING),
                       if_indextoname(UInt32(info.ifm_index), &name) != nil {
                        let interface = String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) },
                                               as: UTF8.self)
                        // Physical Ethernet/Wi-Fi counters avoid counting VPN tunnel traffic a second time.
                        if interface.hasPrefix("en") {
                            counters[interface] = .init(first: info.ifm_data.ifi_ibytes, second: info.ifm_data.ifi_obytes)
                        }
                    }
                }
                offset += messageSize
            }
            return counters
        }
    }

    private func startHealth(power: Bool, bluetooth: Bool) {
        // Combine due reports in one process. Charge and power come directly from IOKit.
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["-json", "-detailLevel", "mini"] + (power ? ["SPPowerDataType"] : []) + (bluetooth ? ["SPBluetoothDataType"] : [])
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let now = ProcessInfo.processInfo.systemUptime
        // Back off after failure instead of retrying at every UI tick.
        if power { healthRefreshTime = now - 3540 }
        if bluetooth {
            devicesTime = now - 90
            devices = DeviceCharge.includingHID([])
        }
        do { try process.run() } catch {
            return
        }
        healthProcess = process
        healthTimeout = Task {
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            finishHealth(process, result: nil)
        }
        // Drain the pipe independently so a slow profiler never holds the sampler actor.
        DispatchQueue.global(qos: .utility).async {
            let data = try? output.fileHandleForReading.readToEnd()
            process.waitUntilExit()
            let result = process.terminationStatus == 0 ? data.flatMap { Report($0, power: power, bluetooth: bluetooth) } : nil
            Task { await self.finishHealth(process, result: result) }
        }
    }

    private func finishHealth(_ process: Process, result: Report?) {
        guard process === healthProcess else { return }
        healthTimeout?.cancel()
        healthTimeout = nil
        if process.isRunning { process.terminate() }
        healthProcess = nil
        let now = ProcessInfo.processInfo.systemUptime
        if let health = result?.health {
            cachedHealth = health
            healthRefreshTime = now
            cachedBattery = Self.battery(health: health)
        }
        if let readings = result?.devices {
            devices = readings
            devicesTime = now

        }
    }
}

private struct Report {
    let health: BatteryHealth?
    let devices: [DeviceCharge]?

    init?(_ data: Data, power: Bool, bluetooth: Bool) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: [[String: Any]]] else { return nil }
        health = power ? BatteryHealth.parse(json) : nil
        devices = bluetooth ? DeviceCharge.includingHID(DeviceCharge.bluetooth(json)) : nil
    }
}

private struct BatteryHealth {
    let maximumCapacity: Double?
    let cycles: Int?
    let condition: String?

    static func parse(_ power: [String: [[String: Any]]]) -> BatteryHealth? {
        guard let entry = power["SPPowerDataType"]?.first(where: { $0["_name"] as? String == "spbattery_information" }),
              let health = entry["sppower_battery_health_info"] as? [String: Any] else { return nil }
        let capacity = (health["sppower_battery_health_maximum_capacity"] as? String)?
            .components(separatedBy: "%").first?.trimmingCharacters(in: .whitespacesAndNewlines)
        let percentage = capacity.flatMap { Double($0.replacingOccurrences(of: ",", with: ".")) }
            .flatMap { (0...100).contains($0) ? $0 : nil }
        let condition: String?
        switch health["sppower_battery_health"] as? String {
        case "Good", "Normal", "sppower_battery_health_normal": condition = L10n.text("Normal")
        case "Service Recommended", "sppower_battery_health_service_recommended": condition = L10n.text("Service Recommended")
        default: condition = health["sppower_battery_health"] as? String
        }
        return .init(maximumCapacity: percentage, cycles: health["sppower_battery_cycle_count"] as? Int,
                     condition: condition)
    }
}
