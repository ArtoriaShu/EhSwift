import ComicCore
import SwiftUI

@main
public struct ComicClientApp: App {
    @State private var store = AppStore()

    public init() {}

    public var body: some Scene {
        WindowGroup {
            AdaptiveRootView(store: store)
                .preferredColorScheme(preferredColorScheme)
                .environment(\.locale, store.l10n.locale)
                .environment(\.appL10n, store.l10n)
                .task {
                    await store.bootstrap()
                }
        }
    }

    private var preferredColorScheme: ColorScheme? {
        switch store.settings.appearance {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
