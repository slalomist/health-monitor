import AppKit
import ServiceManagement
import SwiftUI

enum Card: String, CaseIterable {
    case devices, storage, memory, battery, cpu, thermal, network

    var title: String {
        switch self {
        case .devices: L10n.text("Devices")
        case .storage: L10n.text("Storage")
        case .memory: L10n.text("Memory")
        case .battery: L10n.text("Battery")
        case .cpu: L10n.text("CPU")
        case .thermal: L10n.text("CPU temperature")
        case .network: L10n.text("Network")
        }
    }

    var symbol: String {
        switch self {
        case .devices: "headphones"
        case .storage: "internaldrive"
        case .memory: "memorychip"
        case .battery: "battery.75percent"
        case .cpu: "cpu"
        case .thermal: "thermometer.medium"
        case .network: "arrow.up.arrow.down"
        }
    }
}

@MainActor
final class MonitorModel: ObservableObject {
    @Published private(set) var snapshot: Snapshot?
    @Published private(set) var expanded: Set<Card> = []
    @Published private(set) var eventPressure: Pressure?
    var pressure: Pressure? { snapshot?.memoryPressure ?? eventPressure }
    var needsMemory: Bool { Self.needsMemory(pressure) }

    nonisolated static func needsMemory(_ level: Pressure?) -> Bool {
        level == .elevated || level == .high || level == .critical
    }

    private let pressureSource = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)

    func observePressure(_ changed: @escaping @MainActor (Bool) -> Void) {
        pressureSource.setEventHandler { [weak self] in
            guard let self else { return }
            let flags = pressureSource.data
            eventPressure = flags.contains(.critical) ? .critical : flags.contains(.warning) ? .elevated : .normal
            changed(Self.needsMemory(eventPressure))
        }
        pressureSource.activate()
    }

    private let sampler = Sampler()
    private var sampling: Task<Void, Never>?
    private var session = 0
    private var revision = 0
    private var details = DetailRequest()

    func start() {
        guard sampling == nil else { return }
        session += 1
        let session = self.session
        sampling = Task { [weak self, sampler] in
            while !Task.isCancelled {
                guard let request = self?.details else { return }
                let sample = await sampler.sample(session: session, details: request)
                guard !Task.isCancelled else { return }
                self?.publish(sample, for: request)
                try? await Task.sleep(for: .seconds(3), tolerance: .milliseconds(300))
            }
        }
    }

    func stop() {
        sampling?.cancel()
        Task { [sampler, session] in await sampler.stop(session: session) }
        sampling = nil
        snapshot = nil
        expanded.removeAll()
        details = DetailRequest()
    }

    func toggle(_ card: Card) {
        let opened = expanded.insert(card).inserted
        if !opened { expanded.remove(card) }
        revision += 1
        switch card {
        case .devices:
            details.devicesRevision = opened ? revision : nil
        case .network:
            details.networkRevision = opened ? revision : nil
            snapshot?.network = nil
            snapshot?.networkSampling = opened
        case .cpu:
            details.processesRevision = opened ? revision : nil
            snapshot?.processLoads = nil
            snapshot?.processesSampling = opened
        default:
            break
        }
    }

    private func publish(_ sample: Snapshot, for request: DetailRequest) {
        var sample = sample
        if request.networkRevision != details.networkRevision {
            sample.network = nil
            sample.networkSampling = details.networkRevision != nil
        }
        if request.processesRevision != details.processesRevision {
            sample.processLoads = nil
            sample.processesSampling = details.processesRevision != nil
        }
        snapshot = sample
    }
}

@MainActor
final class LoginModel: ObservableObject {
    @Published private(set) var requested = true
    @Published private(set) var status: SMAppService.Status = .notRegistered
    @Published private(set) var failed = false
    private let service = SMAppService.mainApp
    private let preference = "LaunchAtLoginRequested"

    func start() {
        if let saved = UserDefaults.standard.object(forKey: preference) as? Bool {
            requested = saved
            refresh()
        } else {
            apply(true)
        }
    }

    func apply(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: preference)
        requested = value
        refresh()
        failed = false
        do {
            if value && status != .enabled && status != .requiresApproval {
                try service.register()
            } else if !value && (status == .enabled || status == .requiresApproval) {
                try service.unregister()
            }
        } catch {
            failed = true
        }
        refresh()
    }

    func refresh() {
        status = service.status
    }

    var message: String? {
        switch status {
        case .enabled: return requested ? nil : L10n.text("Launch at login is still enabled in macOS.")
        case .requiresApproval: return L10n.text("Approve launch at login in System Settings.")
        case .notRegistered: return requested ? L10n.text("Launch at login is disabled in macOS.") : nil
        case .notFound: return requested ? L10n.text("macOS could not find the login item.") : nil
        @unknown default: return L10n.text("The login item status is unavailable.")
        }
    }

    var canRetry: Bool {
        failed || (requested && status != .enabled && status != .requiresApproval)
            || (!requested && (status == .enabled || status == .requiresApproval))
    }
}

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let monitor = MonitorModel()
    private let login = LoginModel()
    private let popover = NSPopover()
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "waveform.path.ecg",
                                accessibilityDescription: "Health Monitor")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "Health Monitor"
            button.setAccessibilityLabel("Health Monitor")
            button.target = self
            button.action = #selector(togglePopover)
        }
        statusItem = item
        monitor.observePressure { [weak item] warning in
            let title = warning ? L10n.text("Memory is low. Close tabs or apps you no longer need.") : "Health Monitor"
            let icon = NSImage(systemSymbolName: warning ? "exclamationmark.triangle" : "waveform.path.ecg",
                               accessibilityDescription: title)
            icon?.isTemplate = true
            item?.button?.image = icon
            item?.button?.toolTip = title
            item?.button?.setAccessibilityLabel(title)
        }
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        popover.contentSize = NSSize(width: MonitorView.width, height: 420)
        popover.contentViewController = NSHostingController(rootView: MonitorView(
            monitor: monitor, login: login,
            close: { [weak self] in self?.popover.performClose(nil) },
            resize: { [weak self] height in
                guard let self, abs(popover.contentSize.height - height) >= 1 else { return }
                popover.contentSize = NSSize(width: MonitorView.width, height: height)
            }))
        login.start()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        login.refresh()
    }

    @objc private func togglePopover() {
        guard let button = statusItem?.button else { return }
        if popover.isShown {
            popover.performClose(button)
        } else {
            login.refresh()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            monitor.start()
        }
    }

    func popoverWillClose(_ notification: Notification) {
        monitor.stop()
    }
}

@main
struct HealthMonitor {
    @MainActor
    static func main() {
        switch CommandLine.arguments.dropFirst().first {
        case "--self-check":
            exit(Checks.run())
        case "--diagnose":
            Task {
                let sampler = Sampler()
                let details = DetailRequest(networkRevision: 1, processesRevision: 1)
                _ = await sampler.sample(session: 1, details: details)
                try? await Task.sleep(for: .seconds(2))
                let snapshot = await sampler.sample(session: 1, details: details)
                await sampler.stop(session: 1)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                do {
                    let output = try encoder.encode(snapshot)
                    print(String(decoding: output, as: UTF8.self))
                    exit(0)
                } catch {
                    FileHandle.standardError.write(Data(L10n.text("Could not write the diagnostic snapshot.\n").utf8))
                    exit(1)
                }
            }
            RunLoop.main.run()
        default:
            let app = NSApplication.shared
            let delegate = AppDelegate()
            app.delegate = delegate
            app.setActivationPolicy(.accessory)
            withExtendedLifetime(delegate) { app.run() }
        }
    }
}
