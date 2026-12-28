import AppKit
import Observation
import UserNotifications

/// Ce qui ne marche pas et que rien d'autre ne montre : export Obsidian, notifications, sauvegarde quotidienne.
/// Affiché en bas du panneau et à côté du réglage concerné.
@MainActor @Observable
final class AppStatus {
    /// Dernière écriture dans Obsidian refusée, ou dossier choisi disparu.
    var exportFailed = false
    var backupFailed = false
    /// Notifications refusées à Doneko dans les réglages du Mac, alors que des rappels sont demandés.
    private(set) var notificationsDenied = false
    private(set) var exportFolderMissing = false

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Relit ce qui change hors de l'app : le dossier d'export et l'autorisation des notifications.
    func refresh() async {
        let folder = defaults.string(forKey: SettingsKey.obsidianFolder) ?? ""
        if folder.isEmpty { exportFailed = false }
        exportFolderMissing = !folder.isEmpty && !FileManager.default.fileExists(atPath: folder)
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        notificationsDenied = settings.authorizationStatus == .denied && defaults.integer(forKey: SettingsKey.reminderHour) >= 0
    }

    /// Le problème à montrer dans le panneau. Les notifications refusées n'en sont pas un : simple invitation à les activer.
    var problem: String? {
        if exportFolderMissing { return "Dossier Obsidian introuvable" }
        if exportFailed { return "Export Obsidian impossible" }
        if backupFailed { return "Sauvegarde impossible" }
        return nil
    }

    /// Réglages du Mac › Notifications.
    static func openNotificationSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
    }
}
