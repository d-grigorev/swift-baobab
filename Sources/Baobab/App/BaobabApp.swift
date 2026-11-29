import AppKit
import SwiftUI

/// Installs the activation policy for unbundled (SwiftPM) runs: with no
/// Info.plist, LaunchServices registers the process as `BackgroundOnly` — no
/// Dock icon, no Cmd+Tab, activation refused. The policy must be claimed in
/// `applicationWillFinishLaunching`, before LaunchServices snapshots it.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        if Bundle.main.bundleIdentifier == nil {
            NSApp.setActivationPolicy(.regular)
        }
    }
}

@main
struct BaobabApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
        .defaultSize(width: 1000, height: 640)
        .commands {
            MenuCommands(model: model)
        }

        Settings {
            PreferencesView()
                .environment(model)
        }
    }
}
