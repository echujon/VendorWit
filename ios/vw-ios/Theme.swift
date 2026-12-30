import SwiftUI

/// The app's blue-and-black look. Change the colors here to restyle every screen.
enum Theme {
    /// Near-black navy behind everything.
    static let background = Color(red: 0.02, green: 0.03, blue: 0.07)
    /// Slightly lifted navy toward the top of the screen.
    static let backgroundTop = Color(red: 0.04, green: 0.08, blue: 0.18)
    /// Cards and list rows.
    static let surface = Color(red: 0.07, green: 0.11, blue: 0.22)
    /// Buttons, switches, links and the selected tab.
    static let accent = Color(red: 0.24, green: 0.55, blue: 1.00)

    static let backgroundGradient = LinearGradient(
        colors: [backgroundTop, background],
        startPoint: .top,
        endPoint: .center
    )
}

extension View {
    /// Applies the theme to a root screen: dark mode, blue accent, themed bars.
    func themedApp() -> some View {
        self
            .preferredColorScheme(.dark)
            .tint(Theme.accent)
    }

    /// Replaces a Form/List's default gray background with the navy gradient.
    func themedScrollBackground() -> some View {
        self
            .scrollContentBackground(.hidden)
            .background(Theme.backgroundGradient.ignoresSafeArea())
    }

    /// Gives a Form/List section navy rows.
    func themedRows() -> some View {
        listRowBackground(Theme.surface)
    }

    /// Navy navigation and tab bars (iOS only; macOS draws its own window chrome).
    func themedBars() -> some View {
        #if os(iOS)
        self
            .toolbarBackground(Theme.background, for: .navigationBar, .tabBar)
            .toolbarBackground(.visible, for: .navigationBar, .tabBar)
        #else
        self
        #endif
    }
}
