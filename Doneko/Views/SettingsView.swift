import KeyboardShortcuts
import SwiftUI
import UniformTypeIdentifiers

/// Fenêtre « Réglages », ouverte par le bouton ⚙︎ du panneau.
struct SettingsView: View {
    let status: AppStatus
    let updater: Updater
    let backup: DailyBackup

    @AppStorage(SettingsKey.purgeHour) private var purgeHour = 0
    @AppStorage(SettingsKey.reminderHour) private var reminderHour = 9
    @AppStorage(SettingsKey.soundEnabled) private var soundEnabled = false
    @AppStorage(SettingsKey.showCounter) private var showCounter = true
    @AppStorage(SettingsKey.obsidianFolder) private var obsidianFolder = ""
    @AppStorage(SettingsKey.iCloudSync) private var iCloudSync = false
    @State private var isChoosingFolder = false
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    /// Réponse à « Restaurer ».
    @State private var restoreResult: String?

    var body: some View {
        Form {
            KeyboardShortcuts.Recorder("Raccourci pour appeler Doneko", name: .openPanel)
            Picker("Vider « Tombé aujourd'hui » à", selection: $purgeHour) {
                ForEach(0..<24, id: \.self) { hour in
                    Text(hour == 0 ? "minuit" : "\(hour) h").tag(hour)
                }
            }
            Picker(selection: $reminderHour) {
                Text("jamais").tag(-1)
                ForEach(0..<24, id: \.self) { hour in
                    Text(hour == 0 ? "minuit" : "\(hour) h").tag(hour)
                }
            } label: {
                Text("Rappeler les tâches datées à")
                if status.notificationsDenied { Text("macOS bloque les notifications de Doneko") }
            }
            if status.notificationsDenied {
                LabeledContent("Notifications de Doneko") {
                    Button("Ouvrir les réglages du Mac") { AppStatus.openNotificationSettings() }
                }
            }
            Toggle("Petit « pop » quand une tâche tombe", isOn: $soundEnabled)
            Toggle("Afficher le compteur dans la barre de menu", isOn: $showCounter)
            LabeledContent {
                if !obsidianFolder.isEmpty {
                    Button("Arrêter") { obsidianFolder = "" }
                }
                Button(obsidianFolder.isEmpty ? "Choisir…" : "Changer…") { isChoosingFolder = true }
            } label: {
                Text("Exporter les tâches faites dans Obsidian")
                if status.exportFolderMissing {
                    problem("Dossier introuvable : choisis-le de nouveau")
                } else if status.exportFailed {
                    problem("Doneko n'arrive pas à écrire dans ce dossier")
                } else {
                    Text(obsidianFolder.isEmpty
                     ? "Une note par jour, section « Fait avec Doneko »"
                     : "Dossier « \(URL(fileURLWithPath: obsidianFolder).lastPathComponent) »")
                }
            }
            .help((obsidianFolder as NSString).abbreviatingWithTildeInPath)
            .fileImporter(isPresented: $isChoosingFolder, allowedContentTypes: [.folder]) { result in
                if case let .success(url) = result { obsidianFolder = url.path }
            }
            Toggle(isOn: $iCloudSync) {
                Text("Synchroniser avec iCloud Drive")
                Text(ICloudSync.isDriveAvailable ? "Les mêmes tâches sur tous tes Mac" : "iCloud Drive n'est pas activé sur ce Mac")
            }
            .disabled(!ICloudSync.isDriveAvailable && !iCloudSync)
            LabeledContent {
                Menu("Restaurer") {
                    ForEach(backup.backups) { copy in
                        Button(copy.day.formatted(.dueDate)) { restore(copy) }
                    }
                }
                .fixedSize()
                .disabled(backup.backups.isEmpty)
            } label: {
                Text("Sauvegarde quotidienne")
                if status.backupFailed {
                    problem("La copie du jour n'a pas pu être écrite")
                } else {
                    Text(restoreResult ?? "Les 7 derniers jours, sur ce Mac")
                }
            }
            .help("Remet sur la table les tâches disparues depuis ce jour-là, sans toucher aux autres")
            Toggle("Lancer au démarrage", isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { _, enabled in
                    LaunchAtLogin.set(enabled)
                    // Reflète un refus de macOS (version de développement, validation demandée).
                    launchAtLogin = LaunchAtLogin.isEnabled
                }
            LabeledContent {
                switch updater.state {
                case .checking, .installing:
                    ProgressView().controlSize(.small)
                case let .available(release):
                    Button("Installer et relancer") { Task { await updater.install(release) } }
                default:
                    Button("Rechercher") { Task { await updater.check() } }
                }
            } label: {
                Text("Mise à jour")
                Text(updateDetail)
            }
        }
        .formStyle(.grouped)
        .fontDesign(.rounded)
        .frame(width: Theme.Layout.settingsWidth)
        .task { await status.refresh() }
        .onChange(of: obsidianFolder) {
            status.exportFailed = false
            Task { await status.refresh() }
        }
        .onChange(of: reminderHour) { Task { await status.refresh() } }
        // Retour des réglages du Mac.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await status.refresh() }
        }
    }

    private func problem(_ text: String) -> some View {
        Text(text).foregroundStyle(Theme.Palette.griotte)
    }

    private func restore(_ copy: DailyBackup.Backup) {
        restoreResult = switch backup.restore(copy) {
        case nil: "Cette copie est illisible"
        case 0: "Aucune tâche n'avait disparu"
        case 1: "1 tâche remise sur la table"
        case let count?: "\(count) tâches remises sur la table"
        }
    }

    private var updateDetail: String {
        switch updater.state {
        case .idle: "Version \(Updater.currentVersion)"
        case .checking: "Recherche d'une nouvelle version…"
        case .upToDate: "Doneko \(Updater.currentVersion) est la dernière version"
        case .checkFailed: "GitHub ne répond pas, réessaie plus tard"
        case let .available(release): "Doneko \(release.version) est disponible"
        case .installing: "Installation… Doneko va se relancer"
        case .installFailed: "L'installation a échoué : télécharge le DMG sur GitHub"
        }
    }
}
