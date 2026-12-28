import Foundation

/// Sauvegarde quotidienne : une copie de la liste par jour, sur ce Mac, les 7 dernières gardées. Elle sert à remettre sur
/// la table des tâches disparues (Réglages › Sauvegarde quotidienne).
final class DailyBackup {
    static let defaultFolder = Persistence.defaultURL.deletingLastPathComponent().appendingPathComponent("Sauvegardes", isDirectory: true)
    static let kept = 7

    struct Backup: Identifiable {
        let day: Date
        let url: URL
        var id: URL { url }
    }

    private let store: TodoStore
    private let folder: URL
    private let clock: Clock
    private let calendar: Calendar

    init(store: TodoStore, folder: URL = DailyBackup.defaultFolder, clock: Clock = SystemClock(), calendar: Calendar = .current) {
        self.store = store
        self.folder = folder
        self.clock = clock
        self.calendar = calendar
    }

    /// Copie du jour, si elle n'existe pas encore. Liste vide : rien, pour ne pas chasser une bonne copie.
    /// `false` si l'écriture est impossible.
    @discardableResult
    func run() -> Bool {
        let url = folder.appendingPathComponent("\(name(of: clock.now())).json")
        guard !FileManager.default.fileExists(atPath: url.path), let data = store.backupData() else { return true }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            NSLog("Doneko : sauvegarde quotidienne impossible (\(error))")
            return false
        }
        for old in backups.dropFirst(Self.kept) { try? FileManager.default.removeItem(at: old.url) }
        return true
    }

    /// Copies disponibles, la plus récente en premier. Les autres fichiers du dossier ne comptent pas.
    var backups: [Backup] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { url in
            let parts = url.deletingPathExtension().lastPathComponent.split(separator: "-").compactMap { Int($0) }
            guard url.pathExtension == "json", parts.count == 3,
                  let day = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
                  name(of: day) == url.deletingPathExtension().lastPathComponent else { return nil }
            return Backup(day: day, url: url)
        }.sorted { $0.day > $1.day }
    }

    /// Nombre de tâches remises sur la table, `nil` si la copie est illisible.
    func restore(_ backup: Backup) -> Int? {
        guard let data = try? Data(contentsOf: backup.url), let list = try? Persistence.decode(data) else { return nil }
        return store.restore(list)
    }

    private func name(of date: Date) -> String {
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }
}
