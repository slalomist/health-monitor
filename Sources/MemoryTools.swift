import SwiftUI
import AppKit

struct MemoryTools: View {
    private struct Entry: Identifiable {
        let app: NSRunningApplication
        let bytes: UInt64
        var id: pid_t { app.processIdentifier }
        var name: String { app.localizedName ?? L10n.text("App") }
    }

    @ViewState private var apps: [Entry] = []
    @ViewState private var selection: Entry?
    @ViewState private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let entry = selection {
                Text(L10n.text("Quit “%@”? Save your documents first.", entry.name))
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(L10n.text("Cancel")) { selection = nil }
                    Button(L10n.text("Quit app")) {
                        selection = nil
                        message = !entry.app.isTerminated && entry.app.terminate()
                            ? L10n.text("Quit requested. Check the app’s windows.") : L10n.text("Could not request that the app quit.")
                        refresh()
                    }
                }
            } else {
                if !apps.isEmpty {
                    Text(L10n.text("Main app processes · in memory")).foregroundStyle(.secondary)
                    ForEach(apps) { entry in
                        HStack {
                            Text(entry.name).lineLimit(1)
                            Spacer()
                            Text(MetricText.residentMemory(entry.bytes))
                            Button(L10n.text("Quit…")) { selection = entry }
                        }
                    }
                }
                if let message { Text(message).fixedSize(horizontal: false, vertical: true) }
                HStack {
                    Button(L10n.text("Activity Monitor")) {
                        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
                    }
                    Button(L10n.text("Refresh")) { message = nil; refresh() }
                }
            }
        }
        .font(.system(size: 12))
        .controlSize(.small)
        .onAppear { refresh() }
    }

    private func refresh() {
        let entries: [Entry] = NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, app.bundleIdentifier != "com.apple.finder",
                  app != .current, !app.isTerminated else { return nil }
            var info = proc_taskinfo()
            let size = Int32(MemoryLayout.size(ofValue: info))
            guard proc_pidinfo(app.processIdentifier, PROC_PIDTASKINFO, 0, &info, size) == size else { return nil }
            return Entry(app: app, bytes: info.pti_resident_size)
        }
        apps = Array(entries.sorted { $0.bytes > $1.bytes }.prefix(3))
    }
}
