import SwiftUI
#if LOCKREADER_APP
import ReaderCore
#endif

extension ReaderTheme {
    var paper: Color { color(paperRGB) }
    var ink: Color { color(inkRGB) }
    var surface: Color { color(surfaceRGB) }
    var colorScheme: ColorScheme { self == .black ? .dark : .light }

    private func color(_ rgb: UInt32) -> Color {
        Color(.sRGB, red: Double((rgb >> 16) & 255) / 255,
              green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

extension View {
    func readingPresentation(_ theme: ReaderTheme) -> some View {
        background(theme.paper.ignoresSafeArea())
            .tint(theme.ink)
            .preferredColorScheme(theme.colorScheme)
    }

    func readingNavigationBar(_ theme: ReaderTheme) -> some View {
        toolbarBackground(theme.paper, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(theme.colorScheme, for: .navigationBar)
    }
}
