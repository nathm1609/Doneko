import Foundation

/// Contenu de `todos.json` : tâches et dossiers, suppressions comprises.
struct SavedList: Codable, Equatable {
    var items: [TodoItem] = []
    var folders: [Folder] = []
}

/// Lecture / écriture de la liste dans un fichier JSON.
struct Persistence {
    static let defaultURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Doneko", isDirectory: true)
        .appendingPathComponent("todos.json")

    let url: URL

    init(url: URL = Persistence.defaultURL) {
        self.url = url
    }

    var backupURL: URL { url.appendingPathExtension("bak") }

    /// Fichier absent → liste vide. Fichier abîmé → mis de côté en `.bak`, liste vide, jamais de crash.
    /// Fichier pas encore téléchargé ou pas accessible → liste vide, mais il n'est pas abîmé : on n'y touche pas.
    func load() -> SavedList {
        let data: Data
        do {
            guard let current = try currentData() else { return SavedList() }
            data = current
        } catch {
            NSLog("Doneko : todos.json pas lisible pour l'instant (\(error))")
            return SavedList()
        }
        do {
            return try Self.decode(data)
        } catch {
            NSLog("Doneko : todos.json illisible (\(error)), renommé en todos.json.bak")
            try? FileManager.default.removeItem(at: backupURL)
            try? FileManager.default.moveItem(at: url, to: backupURL)
            return SavedList()
        }
    }

    /// Contenu du fichier, `nil` s'il n'existe pas. Fichier iCloud pas à jour sur cet appareil : iCloud est prié de
    /// télécharger la dernière version et l'erreur rend la main tout de suite, sans bloquer l'écran pendant ce temps.
    func currentData() throws -> Data? {
        var url = url
        url.removeAllCachedResourceValues()
        if let status = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus,
           status != .current {
            try? FileManager.default.startDownloadingUbiquitousItem(at: url)
            throw CocoaError(.fileReadUnknown)
        }
        do {
            return try data()
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    /// iOS croit parfois sa copie d'un fichier iCloud à jour pendant des jours alors qu'un autre appareil l'a changé : elle
    /// est effacée de l'appareil (le fichier reste dans iCloud) puis retéléchargée. Seulement si tout ce qu'elle contient
    /// est déjà envoyé ; fichier hors d'iCloud ou en cours de transfert : on n'y touche pas.
    /// shortcut: aucun test du retéléchargement (il faut un vrai iCloud) ; vérifié sur iPhone avec un fichier en retard.
    func redownload() {
        var url = url
        url.removeAllCachedResourceValues()
        let keys: Set<URLResourceKey> = [.isUbiquitousItemKey, .ubiquitousItemIsUploadedKey, .ubiquitousItemIsDownloadingKey]
        guard let values = try? url.resourceValues(forKeys: keys), values.isUbiquitousItem == true,
              values.ubiquitousItemIsUploaded == true, values.ubiquitousItemIsDownloading != true else { return }
        do {
            try FileManager.default.evictUbiquitousItem(at: url)
            try FileManager.default.startDownloadingUbiquitousItem(at: url)
        } catch {
            NSLog("Doneko : impossible de retélécharger \(url.lastPathComponent) (\(error))")
        }
    }

    /// Versions qu'iCloud a mises de côté quand deux appareils ont écrit sans se voir (l'un était hors ligne), avec
    /// leur liste. Celles qu'on ne sait pas lire sont ignorées et restent là.
    /// shortcut: aucun test automatique (il faut un vrai conflit iCloud) ; vérifié par le scénario hors ligne sur iPhone.
    func conflicts() -> [(version: NSFileVersion, list: SavedList)] {
        (NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? []).compactMap { version in
            (try? Self.decode(Data(contentsOf: version.url))).map { (version, $0) }
        }
    }

    /// Versions dont la liste a été fusionnée puis enregistrée : iCloud peut les oublier.
    func resolve(_ versions: [NSFileVersion]) {
        for version in versions {
            version.isResolved = true
            try? version.remove()
        }
    }

    /// Liste du fichier, `nil` s'il n'existe pas, erreur s'il est illisible.
    func read() throws -> SavedList? {
        do {
            return try Self.decode(data())
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    /// Contenu du fichier, lu en coordination avec iCloud : il finit d'abord de le télécharger ou de l'écrire.
    func data() throws -> Data {
        var result: Result<Data, Error> = .failure(CocoaError(.fileReadUnknown))
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, error: &coordinationError) { url in
            result = Result { try Data(contentsOf: url) }
        }
        if let coordinationError { throw coordinationError }
        return try result.get()
    }

    /// Écriture atomique (fichier temporaire puis remplacement), coordonnée avec iCloud.
    func save(_ list: SavedList) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try Self.encode(list)
        var result: Result<Void, Error> = .success(())
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { url in
            result = Result { try data.write(to: url, options: .atomic) }
        }
        if let coordinationError { throw coordinationError }
        try result.get()
    }

    /// Toujours le même contenu pour la même liste : on reconnaît ainsi un fichier qu'on vient d'écrire.
    static func encode(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(value)
    }

    /// Doneko 1.1 et l'app iPhone des étapes 1 à 3 écrivaient seulement le tableau des tâches.
    static func decode(_ data: Data) throws -> SavedList {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let items = try? decoder.decode([TodoItem].self, from: data) { return SavedList(items: items) }
        return try decoder.decode(SavedList.self, from: data)
    }
}
