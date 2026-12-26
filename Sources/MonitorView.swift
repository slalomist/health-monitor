import AppKit
import ServiceManagement
import SwiftUI


// Use the property wrapper because the Command Line Tools omit SwiftUIMacros.
typealias ViewState<Value> = SwiftUI.State<Value>
struct MonitorView: View {
    static let width: CGFloat = 384

    @ObservedObject var monitor: MonitorModel
    @ObservedObject var login: LoginModel
    let close: () -> Void
    let resize: (CGFloat) -> Void
    @ViewState private var contentHeight: CGFloat = 340
    @ViewState private var footerHeight: CGFloat = 52

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Environment(\.accessibilityReduceTransparency) private var opaque
    private static let headerHeight: CGFloat = 66
    private let cornerRadius: CGFloat = 17
    private let spacing: CGFloat = 8
    private var snapshot: Snapshot? { monitor.snapshot }
    private var healthFallback: String {
        snapshot?.healthSampling == false ? L10n.text("No data") : L10n.text("Measuring…")
    }
    private var accent: Color {
        colorScheme == .dark ? Color(red: 0.49, green: 0.91, blue: 0.69)
                             : Color(red: 0.07, green: 0.39, blue: 0.28)
    }
    private var panel: Color {
        colorScheme == .dark ? Color(red: 0.080, green: 0.088, blue: 0.096)
                             : Color(red: 0.942, green: 0.950, blue: 0.946)
    }
    private var cardFill: Color {
        opaque ? panel : colorScheme == .dark ? .white.opacity(0.075) : .white.opacity(0.61)
    }
    private var secondaryText: Color {
        colorScheme == .dark ? Color(red: 0.69, green: 0.73, blue: 0.72)
                             : Color(red: 0.29, green: 0.34, blue: 0.32)
    }
    private var maximumHeight: CGFloat {
        min(710, (NSScreen.main?.visibleFrame.height ?? 800) - 48)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(spacing: spacing) {
                    if monitor.needsMemory && !monitor.expanded.contains(.memory) {
                        Button {
                            monitor.toggle(.memory)
                        } label: {
                            Label(L10n.text("Memory is low. Choose an app to quit"), systemImage: "exclamationmark.triangle.fill")
                                .font(.system(size: 12, weight: .medium))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(.orange)
                    }
                    Grid(horizontalSpacing: spacing, verticalSpacing: spacing) {
                        tileRow(.cpu, .thermal)
                        tileRow(.memory, .storage)
                    }
                    wideCard(.battery)
                    wideCard(.devices)
                    wideCard(.network)
                }
                .padding(.horizontal, 12)
                .padding(.top, 5)
                .padding(.bottom, 1)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    contentHeight = ceil(height)
                }
            }
            .frame(height: min(contentHeight, max(0, maximumHeight - Self.headerHeight - footerHeight)))
            footer
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    footerHeight = ceil(height)
                }
        }
        .frame(width: Self.width)
        .background {
            if opaque { panel }
            else {
                LinearGradient(colors: [accent.opacity(0.14), panel.opacity(0.74), panel.opacity(0.53)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .tint(accent)
        .onExitCommand(perform: close)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            resize(ceil(height))
        }
    }

    private var header: some View {
        HStack(spacing: 11) {
            Image(systemName: "waveform.path.ecg")
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 42, height: 42)
                .modifier(GlassBadge(opaque: opaque))
                .accessibilityHidden(true)
            Text("Health Monitor")
                .font(.system(size: 21, weight: .semibold, design: .rounded))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
                    .frame(width: 29, height: 29)
                    .modifier(GlassBadge(opaque: opaque))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.text("Close panel"))
        }
        .padding(.horizontal, 16)
        .frame(height: Self.headerHeight)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 7) {
            Divider()
            HStack(spacing: 9) {
                Toggle(L10n.text("Launch at login"), isOn: Binding(
                    get: { login.requested },
                    set: { login.apply($0) }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .font(.system(size: 11, weight: .medium))
                Spacer(minLength: 0)
                Button(L10n.text("Quit")) { NSApplication.shared.terminate(nil) }
                    .controlSize(.small)
            }
            if let message = login.message {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(secondaryText)
                HStack(spacing: 10) {
                    if login.status == .requiresApproval {
                        Button(L10n.text("System Settings")) { SMAppService.openSystemSettingsLoginItems() }
                    }
                    if login.canRetry {
                        Button(L10n.text("Retry")) { login.apply(login.requested) }
                    }
                }
                .controlSize(.small)
            } else if login.failed {
                Button(L10n.text("Retry login item setup")) { login.apply(login.requested) }
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private func tileRow(_ first: Card, _ second: Card) -> some View {
        GridRow(alignment: .top) {
            metricButton(first, tile: true)
            metricButton(second, tile: true)
        }
        ForEach([first, second], id: \.self) { card in
            if monitor.expanded.contains(card) {
                detailContent(card)
                    .background(cardFill, in: RoundedRectangle(cornerRadius: cornerRadius))
                    .gridCellColumns(2)
                    .transition(.opacity)
            }
        }
    }

    private func wideCard(_ card: Card) -> some View {
        VStack(spacing: 0) {
            metricButton(card, tile: false)
            if monitor.expanded.contains(card) {
                Divider().padding(.horizontal, 12)
                detailContent(card)
                    .transition(.opacity)
            }
        }
        .background(cardFill, in: RoundedRectangle(cornerRadius: cornerRadius))
    }

    private func metricButton(_ card: Card, tile: Bool) -> some View {
        let open = monitor.expanded.contains(card)
        let metric = summary(card)
        return Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                monitor.toggle(card)
            }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                if tile {
                    HStack(spacing: 5) {
                        metricIcon(card)
                        Text(card.title)
                            .font(.system(size: 12, weight: .semibold))
                        Spacer(minLength: 0)
                        chevron(open)
                    }
                    metricValue(metric, size: 21)
                        .padding(.top, 3)
                    if let subtitle = metric.subtitle {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(metric.statusColor ?? secondaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    Spacer(minLength: 0)
                    meter(metric.progress)
                } else {
                    HStack(spacing: 8) {
                        metricIcon(card)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(card.title)
                                .font(.system(size: 12, weight: .semibold))
                            if let subtitle = metric.subtitle {
                                Text(subtitle)
                                    .font(.system(size: 11))
                                    .foregroundStyle(secondaryText)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            }
                        }
                        Spacer(minLength: 2)
                        metricValue(metric, size: card == .network || metric.value.count > 10 ? 12 : 17)
                            .fixedSize(horizontal: true, vertical: false)
                        chevron(open)
                    }
                    meter(metric.progress)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: tile ? 96 : 42, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(CardButtonStyle())
        .background {
            if tile {
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(cardFill)
                    .strokeBorder(open ? accent.opacity(0.65) : Color.primary.opacity(0.10))
            }
        }
        .accessibilityLabel(card.title)
        .accessibilityValue(([metric.value, metric.subtitle].compactMap { $0 } + [open ? L10n.text("Expanded") : L10n.text("Collapsed")]).joined(separator: ", "))
        .accessibilityHint(open ? L10n.text("Hide details") : L10n.text("Show details"))
    }

    private func metricIcon(_ card: Card) -> some View {
        Image(systemName: card.symbol)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(accent)
            .frame(width: 17)
            .accessibilityHidden(true)
    }

    private func chevron(_ open: Bool) -> some View {
        Image(systemName: "chevron.down")
            .font(.system(size: 9, weight: .semibold))
            .rotationEffect(.degrees(open ? 180 : 0))
            .foregroundStyle(secondaryText)
            .accessibilityHidden(true)
    }

    private func metricValue(_ metric: Summary, size: CGFloat) -> some View {
        Text(metric.value)
            .font(.system(size: metric.available ? size : min(size, 13), weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(metric.available ? Color.primary : secondaryText)
            .lineLimit(1)
            .minimumScaleFactor(0.76)
    }

    @ViewBuilder
    private func meter(_ progress: Double?) -> some View {
        if let progress {
            GeometryReader { geometry in
                Capsule()
                    .fill(Color.primary.opacity(0.10))
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(accent)
                            .frame(width: geometry.size.width * min(max(progress / 100, 0), 1))
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: progress)
                    }
            }
            .frame(height: 3)
            .accessibilityHidden(true)
        }
    }

    private func detailContent(_ card: Card) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            detail(card)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private struct Summary {
        let value: String
        var subtitle: String?
        var progress: Double?
        var statusColor: Color?
        var available = true
    }

    private func summary(_ card: Card) -> Summary {
        let awaiting = snapshot == nil ? L10n.text("Measuring…") : L10n.text("No data")
        switch card {
        case .storage:
            guard let disk = snapshot?.storage,
                  let free = disk.availablePercent else {
                return .init(value: awaiting, subtitle: L10n.text("Free"), available: false)
            }
            return .init(value: MetricText.bytes(disk.available),
                         subtitle: L10n.text("Free · %@", MetricText.percent(free)), progress: free)
        case .memory:
            let pressure = monitor.pressure
            let pressureText = pressure.map { L10n.text("Pressure · %@", $0.label) } ?? L10n.text("Used")
            guard let memory = snapshot?.memory else {
                return .init(value: awaiting, subtitle: pressureText, statusColor: statusColor(pressure), available: false)
            }
            return .init(value: "\(MetricText.memory(memory.used)) / \(MetricText.memory(memory.total))",
                         subtitle: pressureText, progress: MetricMath.ratio(memory.used, of: memory.total),
                         statusColor: statusColor(pressure))
        case .battery:
            let battery = snapshot?.battery
            let charge = battery?.charge
            let capacity = battery?.maximumCapacity.map { MetricText.percent($0) } ?? healthFallback
            let power = battery?.onAC.map { $0 ? L10n.text("On AC power") : L10n.text("On battery") }
                ?? (snapshot == nil ? "" : L10n.text("Power source unknown"))
            let subtitle = ([power, L10n.text("Max capacity %@", capacity)].filter { !$0.isEmpty }).joined(separator: " · ")
            return .init(value: charge.map { MetricText.percent($0) } ?? awaiting, subtitle: subtitle,
                         progress: charge, available: charge != nil)
        case .cpu:
            let cpu = snapshot?.cpu
            let loading = snapshot?.cpuSampling == true ? L10n.text("Measuring…") : awaiting
            return .init(value: cpu.map { MetricText.percent($0) } ?? loading,
                         progress: cpu, available: cpu != nil)
        case .thermal:
            let state = snapshot?.thermalPressure
            let celsius = snapshot?.celsius
            return .init(value: celsius.map(MetricText.temperature) ?? awaiting,
                         subtitle: state?.label ?? awaiting,
                         statusColor: statusColor(state), available: celsius != nil)
        case .devices:
            let list = (snapshot?.devices ?? []) + [snapshot?.phone].compactMap { $0 }
            if !list.isEmpty {
                let compact = list.map(\.level).joined(separator: " · ")
                let names = list.map(\.name).joined(separator: " · ")
                return .init(value: compact.count <= 21 ? compact : L10n.text("Total · %@", list.count.formatted()),
                             subtitle: names)
            }
            let loading = snapshot?.devicesSampling == true ? L10n.text("Measuring…") : awaiting
            return .init(value: loading, subtitle: L10n.text("Bluetooth and iPhone"), available: false)
        case .network:
            return .init(value: snapshot?.network.map { "↓ " + MetricText.speed($0.received) } ?? L10n.text("Transfer rate"), available: snapshot?.network != nil)
        }
    }

    @ViewBuilder
    private func detail(_ card: Card) -> some View {
        switch card {
        case .storage:
            row(L10n.text("Total capacity"), snapshot?.storage.map { MetricText.bytes($0.total) })
            row(L10n.text("Used space"), snapshot?.storage.map { MetricText.bytes($0.used) })
        case .devices:
            if let phone = snapshot?.phone { row(phone.name, phone.level) }
            ForEach(Array((snapshot?.devices ?? []).enumerated()), id: \.offset) { _, device in
                row(device.name, device.level)
            }
            if snapshot?.devicesSampling == true {
                note(L10n.text("Refreshing readings…"))
            } else if snapshot?.devices?.isEmpty != false {
                note(L10n.text("No Bluetooth readings. Connect a device and check that macOS recognizes it."))
            }
            if snapshot?.phone == nil {
                note(L10n.text("For iPhone, use Shortcuts to save the battery level as a number in iCloud Drive → Shortcuts → HealthMonitor.txt."))
            }
        case .memory:
            note(monitor.needsMemory ? L10n.text("Save your work. Close browser tabs or quit an app you no longer need.") : L10n.text("macOS frees cached memory automatically. Quit apps if memory is low."))
            MemoryTools()
            row(L10n.text("Compressed memory"), snapshot?.memory.map { MetricText.memory($0.compressed) })
        case .battery:
            row(L10n.text("Charge cycles"), snapshot?.battery?.cycles.map { String($0) } ?? healthFallback)
            row(L10n.text("Condition"), snapshot?.battery?.condition ?? healthFallback)
        case .cpu:
            if let loads = snapshot?.processLoads {
                Text(L10n.text("Processes · %@", loads.count.formatted()))
                    .font(.system(size: 12, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(loads) { process in
                            row(process.name, process.percent.map { MetricText.processPercent($0) } ?? L10n.text("Unavailable"))
                                .padding(.vertical, 5)
                                .help(process.name)
                            Divider()
                        }
                    }
                    .padding(.leading, 9)
                    .padding(.trailing, 11)
                }
                .background(panel, in: RoundedRectangle(cornerRadius: 8))
                .frame(height: 140)
                .accessibilityLabel(L10n.text("Processes by CPU usage"))
                note(L10n.text("100% represents one CPU core."))
            } else {
                note(snapshot?.processesSampling == false ? L10n.text("Process list unavailable") : L10n.text("Measuring…"))
            }
        case .thermal:
            note(L10n.text("Temperature is the highest available CPU core reading. macOS reports the thermal state."))
            row(Pressure.normal.label, L10n.text("No thermal pressure"))
            row(Pressure.elevated.label, L10n.text("The system is warm"))
            row(Pressure.high.label, L10n.text("Performance may be limited"))
            row(Pressure.critical.label, L10n.text("Reduce the workload and let your Mac cool down"))
        case .network:
            let fallback = snapshot?.networkSampling == false ? L10n.text("No data") : L10n.text("Measuring…")
            row(L10n.text("Download"), snapshot?.network.map { MetricText.speed($0.received) } ?? fallback)
            row(L10n.text("Upload"), snapshot?.network.map { MetricText.speed($0.sent) } ?? fallback)
        }
    }

    private func row(_ label: String, _ value: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .foregroundStyle(secondaryText)
            Spacer(minLength: 4)
            Text(value ?? (snapshot == nil ? L10n.text("Measuring…") : L10n.text("No data")))
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .layoutPriority(1)
        }
        .font(.system(size: 11))
        .accessibilityElement(children: .combine)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func statusColor(_ pressure: Pressure?) -> Color? {
        switch pressure {
        case .normal: return colorScheme == .dark ? Color(red: 0.52, green: 0.84, blue: 0.66)
                                                    : Color(red: 0.12, green: 0.38, blue: 0.25)
        case .elevated: return colorScheme == .dark ? Color(red: 0.97, green: 0.77, blue: 0.42)
                                                      : Color(red: 0.48, green: 0.30, blue: 0.08)
        case .high, .critical: return colorScheme == .dark ? Color(red: 1, green: 0.65, blue: 0.63)
                                                             : Color(red: 0.64, green: 0.19, blue: 0.23)
        case nil: return nil
        }
    }
}

private struct CardButtonStyle: ButtonStyle {
    @ViewState private var hover = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.primary.opacity(configuration.isPressed ? 0.09 : hover ? 0.04 : 0),
                        in: RoundedRectangle(cornerRadius: 17))
            .onHover { hover = $0 }
    }
}


private struct GlassBadge: ViewModifier {
    let opaque: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26, *), !opaque {
            content.glassEffect(.regular, in: Circle())
        } else {
            content.background(Color.primary.opacity(0.08), in: Circle())
        }
    }
}
