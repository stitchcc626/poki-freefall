import SwiftUI

/// Settings › Task Logs: every kept task execution log, newest first. A log opens as text and
/// can be exported as a .txt file through the system share sheet.
struct TaskLogsPage: View {
    @State private var logs: [TaskExecutionLog.Summary] = []
    @State private var loading = true

    var body: some View {
        List {
            if loading {
                HStack { ProgressView(); Text("Loading…") }
            } else if logs.isEmpty {
                Text("No task logs yet. Logs keep the latest 30 tasks.")
                    .foregroundStyle(Color(.secondaryLabel))
            } else {
                ForEach(logs) { log in
                    NavigationLink {
                        TaskLogDetailPage(log: log)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: log.task.isEmpty ? "（无文字指令）" : log.task)
                                .font(.allo(.body))
                                .lineLimit(2)
                            Text(verbatim: "\(log.startedAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(AppLocalization.locale))) · \(Self.size(log.bytes))")
                                .font(.allo(.footnote))
                                .foregroundStyle(Color(.secondaryLabel))
                        }
                    }
                }
            }
        }
        .navigationTitle(AppLocalization.text("Task Logs"))
        .navigationBarTitleDisplayMode(.inline)
        .settingsPage()
        .task { await reload() }
        .refreshable { await reload() }
    }

    private func reload() async {
        let list = await Task.detached { TaskExecutionLog.shared.summaries() }.value
        logs = list
        loading = false
    }

    private static func size(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        if bytes < 1024 * 1024 { return String(format: "%.1f KB", Double(bytes) / 1024) }
        return String(format: "%.2f MB", Double(bytes) / 1024 / 1024)
    }
}

/// One task execution log as text, with an Export button that hands the log file to the system
/// share sheet.
struct TaskLogDetailPage: View {
    let log: TaskExecutionLog.Summary
    @State private var text = ""
    @State private var exportProblem: String?

    var body: some View {
        ScrollView {
            Text(verbatim: text)
                .font(.system(.footnote, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .navigationTitle(AppLocalization.text("Task Log"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    export()
                } label: {
                    Label("Export Log", systemImage: "square.and.arrow.up")
                }
            }
        }
        .task {
            let file = log.file
            text = await Task.detached { TaskExecutionLog.shared.text(for: file) }.value
        }
        .alert("Export Failed", isPresented: Binding(get: { exportProblem != nil }, set: { if !$0 { exportProblem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: exportProblem ?? "")
        }
    }

    private func export() {
        guard let url = TaskExecutionLog.shared.exportCopy(of: log) else {
            exportProblem = AppLocalization.text("Poki couldn’t prepare the log file. Try again.")
            return
        }
        if !UpdateShareSheet.present(url) {
            exportProblem = AppLocalization.text("Poki couldn’t open the share sheet. Try again.")
        }
    }
}
