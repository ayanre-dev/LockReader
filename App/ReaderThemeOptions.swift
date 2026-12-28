import ReaderCore
import SwiftUI

struct ReaderThemeOptions: View {
    @ObservedObject var reader: ReaderController

    var body: some View {
        ForEach(ReaderTheme.allCases, id: \.self) { theme in
            Button {
                Task { await reader.setTheme(theme) }
            } label: {
                if reader.settings.theme == theme {
                    Label(theme.title, systemImage: "checkmark")
                } else {
                    Text(theme.title)
                }
            }
        }
    }
}
