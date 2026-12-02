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
