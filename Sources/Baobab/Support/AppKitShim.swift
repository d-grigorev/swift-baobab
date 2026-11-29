import AppKit
import Foundation
import SwiftUI

/// The only place that talks to AppKit directly (plus a couple of tiny calls
/// elsewhere that route through here). Everything else is SwiftUI/Foundation.
enum AppKitShim {
    /// End-of-launch attention handling.
    ///
    /// - Bundled launches must *never* call `NSApp.activate()`: activating
    ///   during the launch transition cancels the system's pending activation
    ///   (verified: with self-activation even Finder-style launches stayed
    ///   backgrounded; without it they raise correctly). We only bounce the
    ///   Dock icon if the system left us in the background.
    /// - Bare `swift run` binaries have no Info.plist, so LaunchServices
    ///   registers them as `BackgroundOnly`: no Dock icon, no Cmd+Tab, and
    ///   activation is refused outright (verified via `lsappinfo`). Claim the
    ///   regular policy explicitly, *then* — there being no pending launch
    ///   activation to cancel — try a late raise; fall back to the bounce.
    static func attentionAfterLaunch() {
        if let bundleID = Bundle.main.bundleIdentifier, !bundleID.isEmpty {
            // Bundled: LS owns the policy and the launch; never self-activate.
            // NSApp is nil in non-app processes (XCTest) — optional-chained.
            if let app = NSApp, !app.isActive {
                app.requestUserAttention(.criticalRequest)
            }
            return
        }

        // The regular policy was already claimed in AppDelegate before
        // launch finished; here we only attempt the raise.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak app = NSApp] in
            guard let app, !app.isActive else { return }
            app.activate()
            if !app.isActive {
                app.requestUserAttention(.criticalRequest)
            }
        }
    }

    static func openInFinder(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    static func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    static func copyToPasteboard(_ string: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(string, forType: .string)
    }

    static var isAppActive: Bool {
        // NSApp is an implicitly-unwrapped global that is nil outside a real
        // application (e.g. XCTest) — never force-unwrap it.
        NSApp?.isActive ?? false
    }

    /// True only inside a real application process (false under XCTest).
    static var isRealApp: Bool {
        NSApp != nil
    }

    /// Reproduces baobab's busy (wait) cursor while scanning.
    static func setBusyCursor(_ busy: Bool) {
        if busy {
            Self.busyCursor.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    private static let busyCursor: NSCursor = {
        let image = NSImage(systemSymbolName: "hourglass", accessibilityDescription: nil)
            ?? NSImage()
        image.size = NSSize(width: 28, height: 28)
        return NSCursor(image: image, hotSpot: NSPoint(x: 4, y: 24))
    }()
}

extension Color {
    /// Window background, used as the "gap" color between chart segments.
    static var canvasBackground: Color { Color(nsColor: .windowBackgroundColor) }
    static var controlBackground: Color { Color(nsColor: .controlBackgroundColor) }
}
