import KeyboardShortcuts
import SwiftUI

@main
struct DonekoApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate

    var body: some Scene {
        // L'icône et le panneau vivent dans MenuBarController (AppKit) ; SwiftUI exige une scène : elle reste invisible.
        MenuBarExtra("Doneko", isInserted: .constant(false)) { EmptyView() }
    }
}

/// Au lancement : store (sur ce Mac ou dans iCloud Drive), sauvegarde et purge quotidiennes, export Obsidian, rappels,
/// icône + panneau, raccourci ⌃⌥⌘D.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var dailyPurge: DailyPurge?
    private var obsidianExport: ObsidianExport?
    private var reminders: Reminders?
    private var iCloudSync: ICloudSync?
    private var menuBar: MenuBarController?
    private var housekeeping: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Lancée pour héberger les tests : ne touche ni à la vraie liste, ni à Obsidian, ni à la barre de menu.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        UserDefaults.standard.register(defaults: [SettingsKey.showCounter: true, SettingsKey.reminderHour: 9])
        let store = TodoStore(persistence: ICloudSync.persistence())
        let status = AppStatus()
        let updater = Updater()
        // Avant la purge : la copie du jour garde ce qu'elle va effacer.
        let backup = DailyBackup(store: store)
        status.backupFailed = !backup.run()
        let menuBar = MenuBarController(store: store, status: status, updater: updater, backup: backup)
        // L'export d'abord : il reprend les tâches faites ailleurs avant que la purge les efface.
        obsidianExport = ObsidianExport(store: store, onResult: { status.exportFailed = !$0 })
        dailyPurge = DailyPurge(store: store)
        reminders = Reminders(store: store, onOpen: { menuBar.show() })
        iCloudSync = ICloudSync(store: store)
        self.menuBar = menuBar
        KeyboardShortcuts.onKeyUp(for: .openPanel) { menuBar.toggle() }
        // Copie et recherche de version : une fois par jour chacune. Vérifiées souvent, car une minuterie s'arrête en veille.
        let daily = {
            status.backupFailed = !backup.run()
            Task {
                await status.refresh()
                await updater.checkDaily()
            }
        }
        daily()
        let timer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { _ in MainActor.assumeIsolated { daily() } }
        timer.tolerance = 60
        housekeeping = timer
    }
}
