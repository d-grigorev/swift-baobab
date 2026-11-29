import Foundation
import UserNotifications

/// "Scan completed" notifications (baobab sends one when the window isn't focused).
///
/// `UNUserNotificationCenter` requires a bundle identifier; when the binary is run
/// as a bare SwiftPM executable there is none, so we degrade to a no-op.
enum ScanNotifications {
    private static var didRequestAuthorization = false

    static func requestAuthorization() {
        guard Bundle.main.bundleIdentifier != nil,
              AppKitShim.isRealApp, // not XCTest
              !didRequestAuthorization
        else { return }
        didRequestAuthorization = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func notifyCompleted(folderName: String) {
        guard Bundle.main.bundleIdentifier != nil,
              AppKitShim.isRealApp, // not XCTest
              !AppKitShim.isAppActive
        else { return }
        requestAuthorization()

        let content = UNMutableNotificationContent()
        content.title = "Scan completed"
        content.body = "Completed scan of “\(folderName)”"
        content.sound = nil

        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { _ in }
    }
}
