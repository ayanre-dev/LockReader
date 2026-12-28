import ReaderCore
import SwiftUI

struct ReaderLayoutPanel: View {
    @ObservedObject var reader: ReaderController
    let close: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Reading settings").font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Done", action: close)
                }

                VStack(alignment: .leading, spacing: 7) {
                    Picker("Font", selection: setting(\.font)) {
                        ForEach(["Mincho", "Gothic", "Rounded"], id: \.self) { Text($0).tag($0) }
                    }
                    .accessibilityIdentifier("reader-font")

                    Stepper(value: setting(\.fontSize), in: 14...36) {
                        Text("Text size \(reader.fontSize)").monospacedDigit()
                    }

                    Picker("Line spacing", selection: setting(\.spacing)) {
                        Text("Compact").tag(1.4)
                        Text("Standard").tag(1.8)
                        Text("Wide").tag(2.2)
                    }

                    Picker("Direction", selection: setting(\.vertical)) {
                        Text("Vertical").tag(true)
                        Text("Horizontal").tag(false)
                    }

                    Picker("Theme", selection: Binding(
                        get: { reader.settings.theme },
                        set: { theme in Task { await reader.setTheme(theme) } }
                    )) {
                        ForEach(ReaderTheme.allCases, id: \.self) { theme in
                            Text(theme.title).tag(theme)
                        }
                    }

                    Toggle("Keep screen awake", isOn: Binding(
                        get: { reader.settings.keepScreenAwake == true },
                        set: { enabled in Task { await reader.setKeepScreenAwake(enabled) } }
                    ))
                }
                .pickerStyle(.segmented)
                .disabled(reader.busy)
            }
            .font(.subheadline)
            .padding(14)
        }
        .frame(maxHeight: 330)
        .foregroundStyle(reader.settings.theme.ink)
        .background(reader.settings.theme.surface, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityIdentifier("reader-settings-panel")
    }

    private func setting<Value>(_ key: WritableKeyPath<ReaderSettings, Value>) -> Binding<Value> {
        Binding(
            get: { reader.settings[keyPath: key] },
            set: { value in
                var next = reader.settings
                next[keyPath: key] = value
                Task { await reader.layout(next) }
            }
        )
    }
}
