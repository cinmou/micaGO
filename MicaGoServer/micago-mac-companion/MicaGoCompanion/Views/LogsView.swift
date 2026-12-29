import SwiftUI

struct LogsPage: View {
    @ObservedObject var logStore: BackendLogStore

    var body: some View {
        SectionCard(title: "Server Log") {
            if logStore.lines.isEmpty {
                Text("No output yet. The log shows output from the server started by this app. Tokens are hidden.")
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    Text(logStore.lines.joined(separator: "\n"))
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 320)
            }
        }
    }
}
