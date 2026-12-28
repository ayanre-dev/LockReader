import SwiftUI

struct PasteChapterSheet: View {
    let appending: Bool
    @ObservedObject var reader: ReaderController
    let submit: (String, String) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var text = ""
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                TextField("Chapter title", text: $title)
                    .listRowBackground(reader.settings.theme.surface)
                Section("Chapter text") {
                    TextEditor(text: $text)
                        .scrollContentBackground(.hidden)
                        .background(reader.settings.theme.surface)
                        .frame(minHeight: 180)
                        .accessibilityLabel("Chapter text")
                    Text("Up to 128 KiB per chapter and 16 chapters per book.")
                        .font(.footnote)
                    if let error = reader.errorMessage {
                        Text(error)
                            .foregroundStyle(.red)
                    }
                }
                .listRowBackground(reader.settings.theme.surface)
            }
            .scrollContentBackground(.hidden)
            .background(reader.settings.theme.paper)
            .disabled(saving)
            .navigationTitle(appending ? "Append Chapter" : "Paste Chapter")
            .navigationBarTitleDisplayMode(.inline)
            .readingNavigationBar(reader.settings.theme)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        reader.errorMessage = nil
                        dismiss()
                    }
                    .disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(appending ? "Append" : "Open") {
                        saving = true
                        reader.errorMessage = nil
                        Task {
                            if await submit(title, text) { dismiss() }
                            saving = false
                        }
                    }
                    .disabled(saving || title.isEmpty || text.isEmpty)
                }
            }
            .interactiveDismissDisabled(saving)
        }
        .readingPresentation(reader.settings.theme)
    }
}
