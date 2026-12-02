import AppKit
import ServiceManagement
import UserNotifications
import os

enum LaunchBehavior {
    static func shouldShowMainWindow(event: NSAppleEventDescriptor?, arguments: [String]) -> Bool {
        if arguments.contains("--background") { return false }
        guard event?.eventID == kAEOpenApplication else { return true }
        let reason = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue
        return reason != keyAELaunchedAsLogInItem && reason != keyAELaunchedAsServiceItem
    }

    @MainActor
    static func retireBackgroundFeatures() {
        let service = SMAppService.mainApp
        if service.status == .enabled || service.status == .requiresApproval {
            do { try service.unregister() }
            catch {
                Logger(subsystem: Bundle.main.bundleIdentifier ?? "TalkZero", category: "Launch")
                    .error("Could not unregister the old login item: \(error.localizedDescription, privacy: .public)")
            }
        }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["talk-zero-update"])
        center.removeDeliveredNotifications(withIdentifiers: ["talk-zero-update"])
    }
}
