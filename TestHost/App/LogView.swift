import SwiftUI
import UserNotifications

/// The on-screen log the UI tests read: one `Text` (identifier `log`) with every event line, and, with
/// `--pending-count`, a `Text` (identifier `pending`) with the center's pending request count after every event.
struct LogView: View {
    let lines: AsyncStream<String>
    let showsPending: Bool
    @State private var entries: [String] = []
    @State private var pending = -1

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(entries.isEmpty ? "log: empty" : entries.joined(separator: "\n"))
                    .font(.footnote.monospaced())
                    .accessibilityIdentifier("log")
                if showsPending {
                    Text("pending: \(pending)")
                        .font(.footnote.monospaced())
                        .accessibilityIdentifier("pending")
                }
            }
            .padding()
        }
        .task {
            for await line in lines {
                entries.append(line)
                if showsPending {
                    pending = await UNUserNotificationCenter.current().pendingNotificationRequests().count
                }
            }
        }
    }
}
