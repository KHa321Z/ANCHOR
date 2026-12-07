import SwiftUI

/// Entry point. For now the app is a shell: a start screen and a live AR session.
/// Guidance logic arrives through AnchorCore (`core/`), on-device perception
/// through `AnchorPerception`, and widgets through `AnchorAR`, as their tasks land.
@main
struct AnchorApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}
