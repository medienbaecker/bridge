import AppKit
import UserNotifications
import BridgeCore

// Never in test mode, and fails quietly if the bundle cannot post notifications.
enum Notify {
    nonisolated(unsafe) static var asked = false

    static func arrived(_ entry: BridgeEntry?, offers: [(value: String, label: String)] = []) {
        guard let entry else { return }
        post(entry, body: "Bridge from \(entry.projectName)", sound: Settings.arrivalSound, offers: offers)
    }

    static func shared(_ entry: BridgeEntry?) {
        guard let entry, let person = entry.person else { return }
        post(entry, body: "Shared by \(person)", sound: Settings.arrivalSound)
    }

    static let answerPrefix = "answer:"
    nonisolated(unsafe) static var categories: [String: UNNotificationCategory] = [:]

    static func category(for entry: BridgeEntry, offers: [(value: String, label: String)]) -> String? {
        guard !offers.isEmpty else { return nil }
        let id = "offers-" + entry.id
        categories[id] = UNNotificationCategory(identifier: id, actions: offers.map {
            UNNotificationAction(identifier: answerPrefix + $0.value, title: $0.label, options: [])
        }, intentIdentifiers: [])
        UNUserNotificationCenter.current().setNotificationCategories(Set(categories.values))
        return id
    }

    static func updated(_ entry: BridgeEntry?) {
        guard let entry, Settings.updateNotices else { return }
        post(entry, body: "Updated · \(entry.projectName)", sound: false, quiet: true)
    }

    static let turnedOff = "Notifications are turned off for Bridge in System Settings."
    static let noBanners = "Desktop is off for Bridge's notifications in System Settings, so a new page shows no banner."

    static func problem() async -> String? {
        if Env.test {
            switch ProcessInfo.processInfo.environment["BRIDGE_NOTIFICATIONS"] {
            case "denied": return turnedOff
            case "silent": return noBanners
            default: return nil
            }
        }
        guard Bundle.main.bundleIdentifier != nil else { return nil }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        if settings.authorizationStatus == .denied { return turnedOff }
        if settings.authorizationStatus == .authorized, settings.alertStyle == .none { return noBanners }
        return nil
    }

    static func openSystemSettings() {
        guard let id = Bundle.main.bundleIdentifier, let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") else { return }
        NSWorkspace.shared.open(url)
    }

    static func post(_ entry: BridgeEntry, body: String, sound: Bool, quiet: Bool = false, offers: [(value: String, label: String)] = []) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        if !asked {
            asked = true
            center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
        let content = UNMutableNotificationContent()
        content.title = entry.title
        content.body = body
        if sound { content.sound = .default }
        content.userInfo = ["location": entry.location]
        content.threadIdentifier = entry.project
        if quiet { content.interruptionLevel = .passive }
        if let category = category(for: entry, offers: offers) { content.categoryIdentifier = category }
        center.add(UNNotificationRequest(identifier: entry.id, content: content, trigger: nil)) { _ in }
    }

    // A banner for a bridge already opened, crossed or removed points at nothing left to do.
    static func withdraw(_ entry: BridgeEntry?) {
        guard let entry, !Env.test, Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [entry.id])
        if categories.removeValue(forKey: "offers-" + entry.id) != nil { UNUserNotificationCenter.current().setNotificationCategories(Set(categories.values)) }
    }
}
