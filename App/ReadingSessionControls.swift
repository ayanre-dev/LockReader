import SwiftUI

struct ReadingSessionControls: View {
    @ObservedObject var reader: ReaderController
    @Environment(\.dismiss) private var dismiss
    @State private var status: String?
    @State private var updating = false

    var body: some View {
        NavigationStack {
            Form {
                if let title = reader.book?.title {
                    Text(title)
                } else {
                    Text("Open an EPUB to start a reading session.")
                }
                Picker("Session length", selection: Binding(
                    get: { reader.lockSessionMinutes },
                    set: { value in Task { await reader.setLockSessionMinutes(value) } }
                )) {
                    ForEach([1, 5, 15, 30, 60, 120, 480], id: \.self) { minutes in
                        Text(label(minutes)).tag(minutes)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("lock-session-length")
                .accessibilityValue(label(reader.lockSessionMinutes))
                .disabled(updating || reader.busy)
                Button("Start Live Activity") {
                    updating = true
                    Task {
                        status = await ReadingActivityCoordinator.start(minutes: reader.lockSessionMinutes)
                        updating = false
                    }
                }
                .disabled(reader.book == nil || updating || reader.busy)
                Button("End Live Activity") {
                    updating = true
                    Task {
                        status = await ReadingActivityCoordinator.end()
                        updating = false
                    }
                }
                .disabled(updating)
                Button("Check App Group") {
                    updating = true
                    Task {
                        status = await ReadingActivityCoordinator.checkAppGroup()
                        updating = false
                    }
                }
                .disabled(updating)
                if let status { Text(status) }
            }
            .navigationTitle("Lock Screen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }

    private func label(_ minutes: Int) -> String {
        if minutes == 1 { return "1 minute" }
        if minutes == 60 { return "1 hour" }
        if minutes >= 120 { return "\(minutes / 60) hours" }
        return "\(minutes) minutes"
    }
}
