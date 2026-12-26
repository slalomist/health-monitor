import SwiftUI
import AppKit

struct MemoryTools: View {
    private struct Entry: Identifiable {
        let app: NSRunningApplication
        let bytes: UInt64
        var id: pid_t { app.processIdentifier }
        var name: String { app.localizedName ?? "Приложение" }
    }

    @ViewState private var apps: [Entry] = []
    @ViewState private var selection: Entry?
    @ViewState private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let entry = selection {
                Text("Закрыть «\(entry.name)»? Сначала сохраните документы.")
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Отмена") { selection = nil }
                    Button("Закрыть приложение") {
                        selection = nil
                        message = !entry.app.isTerminated && entry.app.terminate()
                            ? "Запрос отправлен. Проверьте окна приложения." : "Не удалось запросить закрытие."
                        refresh()
                    }
                }
            } else {
                if !apps.isEmpty {
                    Text("Основные процессы приложений · в ОЗУ").foregroundStyle(.secondary)
                    ForEach(apps) { entry in
                        HStack {
                            Text(entry.name).lineLimit(1)
                            Spacer()
                            Text(ByteCountFormatter.string(fromByteCount: Int64(clamping: entry.bytes), countStyle: .memory))
                            Button("Закрыть…") { selection = entry }
                        }
                    }
                }
                if let message { Text(message).fixedSize(horizontal: false, vertical: true) }
                HStack {
                    Button("Мониторинг системы") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
                    }
                    Button("Обновить") { message = nil; refresh() }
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
