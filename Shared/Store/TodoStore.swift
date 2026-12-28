import CryptoKit
import Foundation
import Observation

@Observable
final class TodoStore {
    /// Tâches à faire et faites ; les supprimées sont à part, dans `tombstones`.
    private(set) var items: [TodoItem]
    /// Tâches supprimées (ou vidées de « Tombé aujourd'hui ») depuis moins de 30 jours. Elles restent dans le fichier
    /// pour que la suppression l'emporte sur l'autre appareil, qui a peut-être encore l'ancienne version.
    @ObservationIgnored private var tombstones: [TodoItem]
    /// Dossiers, dans l'ordre du fichier ; `folders` les donne dans l'ordre de la barre.
    private var liveFolders: [Folder]
    /// Dossiers supprimés depuis moins de 30 jours, gardés pour la même raison que `tombstones`.
    @ObservationIgnored private var buriedFolders: [Folder]
    /// Ce que ⌘Z défait, le plus récent en dernier.
    private var undoStack: [Undo] = []
    @ObservationIgnored private let clock: Clock
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private var persistence: Persistence?
    /// Début du jour en cours : sépare « Aujourd'hui » de « Plus tard ». Avancé par `refreshDay()`.
    private(set) var currentDay: Date
    /// Les tâches faites avant sont masquées (`hideDone`), pas effacées.
    private(set) var doneSince = Date.distantPast

    private enum Undo {
        /// Tâche ajoutée.
        case added(TodoItem.ID)
        /// Tâche avant et après complete / delete / edit / file… : seul ce que l'action a changé est défait.
        case task(TodoItem, after: TodoItem)
        /// Dossier supprimé, et les tâches qu'il contenait.
        case folder(Folder, tasks: [TodoItem.ID])
    }

    /// Sans `persistence`, la liste reste en mémoire (tests).
    init(persistence: Persistence? = nil, clock: Clock = SystemClock(), calendar: Calendar = .current) {
        let saved = persistence?.load() ?? SavedList()
        self.items = saved.items.filter { $0.deletedAt == nil }
        self.tombstones = saved.items.filter { $0.deletedAt != nil }
        self.liveFolders = saved.folders.filter { $0.deletedAt == nil }
        self.buriedFolders = saved.folders.filter { $0.deletedAt != nil }
        self.persistence = persistence
        self.clock = clock
        self.calendar = calendar
        self.currentDay = calendar.startOfDay(for: clock.now())
    }

    /// Tâches à faire, dans l'ordre d'affichage : « Aujourd'hui » puis « Plus tard » (par date),
    /// les prioritaires en tête de chaque groupe, puis dans l'ordre choisi.
    var todos: [TodoItem] { todos(in: nil) }

    /// Sans échéance, ou échéance atteinte ou dépassée.
    var today: [TodoItem] { today(in: nil) }

    /// Échéance après aujourd'hui.
    var later: [TodoItem] { later(in: nil) }

    /// Tâches faites, la plus récente en premier.
    var done: [TodoItem] { done(in: nil) }

    /// Mêmes listes, limitées au dossier choisi dans la barre (`nil` : « Tout »).
    func todos(in folder: Folder.ID?) -> [TodoItem] {
        items.filter { $0.completedAt == nil && isIn(folder, $0) }.sorted { sortKey($0) < sortKey($1) }
    }

    func today(in folder: Folder.ID?) -> [TodoItem] { todos(in: folder).filter { !isLater($0) } }

    func later(in folder: Folder.ID?) -> [TodoItem] { todos(in: folder).filter(isLater) }

    func done(in folder: Folder.ID?) -> [TodoItem] {
        items.filter { ($0.completedAt.map { $0 >= doneSince } ?? false) && isIn(folder, $0) }
            .sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
    }

    /// Dossiers dans l'ordre de la barre.
    var folders: [Folder] {
        liveFolders.sorted { ($0.order, $0.id.uuidString) < ($1.order, $1.id.uuidString) }
    }

    /// Dossier où la tâche est rangée, s'il existe encore.
    func folder(of item: TodoItem) -> Folder? {
        liveFolders.first { $0.id == item.folderID }
    }

    /// Jours de retard d'une tâche à faire, 0 si son échéance n'est pas passée.
    func daysLate(_ item: TodoItem) -> Int {
        guard item.completedAt == nil, let dueDate = item.dueDate, dueDate < currentDay else { return 0 }
        return max(calendar.dateComponents([.day], from: dueDate, to: currentDay).day ?? 0, 1)
    }

    var canUndo: Bool { !undoStack.isEmpty }

    /// Info-bulle et libellé VoiceOver de l'icône : « Doneko — 3 tâches sur la table ».
    var summary: String {
        switch today.count {
        case 0: "Doneko — plus rien sur la table"
        case 1: "Doneko — 1 tâche sur la table"
        case let count: "Doneko — \(count) tâches sur la table"
        }
    }

    /// `folder` : dossier choisi dans la barre ; un `#nom` tapé l'emporte.
    /// `due` : date choisie au calendrier ; une date tapée dans la saisie l'emporte.
    /// `false` si la saisie ne contient pas de titre : rien n'est ajouté.
    @discardableResult
    func add(_ input: String, in folder: Folder.ID? = nil, due: Date? = nil) -> Bool {
        let parsed = parse(input)
        guard !parsed.title.isEmpty else { return false }
        let folderID = parsed.folder.flatMap(addFolder) ?? folder
        let order = (items.map(\.order).max() ?? -1) + 1
        let item = TodoItem(
            title: parsed.title, createdAt: clock.now(), isPriority: parsed.isPriority,
            dueDate: parsed.dueDate ?? due.map(calendar.startOfDay),
            order: order, folderID: folderID, recurrence: parsed.recurrence, updatedAt: stamp(after: nil)
        )
        items.append(item)
        undoStack.append(.added(item.id))
        save()
        return true
    }

    func complete(_ id: TodoItem.ID) {
        guard let i = index(of: id), items[i].completedAt == nil else { return }
        change(i) { $0.completedAt = clock.now() }
        syncNextOccurrence(of: items[i])
        save()
    }

    /// Modifie une tâche : datée pour la synchronisation, et ⌘Z peut la défaire.
    private func change(_ i: Int, _ edit: (inout TodoItem) -> Void) {
        let before = items[i]
        edit(&items[i])
        items[i].updatedAt = stamp(after: before.lastChange)
        undoStack.append(.task(before, after: items[i]))
    }

    /// Décoche une tâche faite : elle revient à sa place dans la liste.
    func uncomplete(_ id: TodoItem.ID) {
        guard let i = index(of: id), items[i].completedAt != nil else { return }
        change(i) { $0.completedAt = nil }
        syncNextOccurrence(of: items[i])
        save()
    }

    /// Tâche récurrente faite : sa suivante attend à la prochaine date. Décochée ou annulée : cette suivante repart,
    /// sauf si elle est déjà faite. Son id se déduit de celui de la tâche : faite sur les deux appareils hors ligne,
    /// la tâche n'a qu'une suivante après la fusion.
    private func syncNextOccurrence(of item: TodoItem) {
        guard let rule = item.recurrence else { return }
        let digest = SHA256.hash(data: Data(item.id.uuidString.utf8))
        let id = NSUUID(uuidBytes: Array(digest)) as UUID
        if item.completedAt == nil {
            if let i = index(of: id), items[i].completedAt == nil { tombstones.append(buried(items.remove(at: i))) }
        } else if index(of: id) == nil {
            // Refaite après une annulation : la suivante revient, datée après sa suppression.
            let buriedVersion = tombstones.first { $0.id == id }
            tombstones.removeAll { $0.id == id }
            let next = nextDueDate(after: item, every: rule)
            items.append(TodoItem(
                id: id, title: item.title, createdAt: clock.now(), isPriority: item.isPriority,
                dueDate: next.date, order: item.order, folderID: item.folderID,
                recurrence: rule, recurrenceDay: next.day, updatedAt: stamp(after: buriedVersion?.lastChange)
            ))
        }
    }

    /// Premier jour de la récurrence après aujourd'hui, compté depuis l'échéance : les jours manqués ne s'accumulent
    /// pas, et « tous les lundis » reste un lundi.
    /// `day` : jour du mois voulu, si ce mois-là est trop court (le 31 devient le 28 février, puis de nouveau le 31 mars).
    private func nextDueDate(after item: TodoItem, every rule: Recurrence) -> (date: Date, day: Int?) {
        let today = calendar.startOfDay(for: clock.now())
        let start = item.dueDate ?? today
        let wanted = item.recurrenceDay ?? calendar.component(.day, from: start)
        let date = (1...).lazy.compactMap { [calendar] count -> Date? in
            guard let date = calendar.date(byAdding: rule.unit, value: count, to: start) else { return nil }
            guard rule == .monthly, let days = calendar.range(of: .day, in: .month, for: date) else { return date }
            let missing = min(wanted, days.count) - calendar.component(.day, from: date)
            return calendar.date(byAdding: .day, value: missing, to: date)
        }.first { $0 > today } ?? today
        return (date, rule == .monthly && calendar.component(.day, from: date) != wanted ? wanted : nil)
    }

    func delete(_ id: TodoItem.ID) {
        guard let i = index(of: id) else { return }
        let item = items.remove(at: i)
        undoStack.append(.task(item, after: item))
        tombstones.append(buried(item))
        save()
    }

    /// Le titre suit les mêmes règles qu'à l'ajout : « ! » final = prioritaire, son absence retire la priorité.
    /// Une date ou un `#nom` tapés remplacent l'échéance ou le dossier ; sans eux, ils restent les mêmes.
    /// Une date déjà au bout du titre en fait partie : « Réunion de lundi » ne perd pas son « lundi ».
    func edit(_ id: TodoItem.ID, title input: String) {
        guard let title = items.first(where: { $0.id == id })?.title else { return }
        let bare = parse(title).title
        let parsed = parse(input, keeping: title.hasPrefix(bare) ? String(title.dropFirst(bare.count)) : "")
        guard !parsed.title.isEmpty else { return }
        // Avant de prendre la position de la tâche : créer le dossier enregistre, et peut réordonner la liste.
        let folderID = parsed.folder.flatMap(addFolder)
        guard let i = index(of: id) else { return }
        var item = items[i]
        item.title = parsed.title
        item.isPriority = parsed.isPriority
        item.dueDate = parsed.dueDate ?? item.dueDate
        item.folderID = folderID ?? item.folderID
        item.recurrence = parsed.recurrence ?? item.recurrence
        if parsed.dueDate != nil || parsed.recurrence != nil { item.recurrenceDay = nil }
        guard item != items[i] else { return }
        change(i) { $0 = item }
        save()
    }

    /// Appui long › « Prioritaire » (iPhone) : la tâche remonte en haut de sa section, ou y reprend sa place.
    func setPriority(_ id: TodoItem.ID, _ isPriority: Bool) {
        guard let i = index(of: id), items[i].isPriority != isPriority else { return }
        change(i) { $0.isPriority = isPriority }
        save()
    }

    /// « Échéance… » : le jour choisi au calendrier, ou `nil` pour retirer l'échéance.
    func setDueDate(_ id: TodoItem.ID, _ date: Date?) {
        let dueDate = date.map(calendar.startOfDay)
        guard let i = index(of: id), items[i].dueDate != dueDate else { return }
        change(i) {
            $0.dueDate = dueDate
            $0.recurrenceDay = nil
        }
        save()
    }

    /// « Répéter » : `nil` arrête la récurrence.
    func setRecurrence(_ id: TodoItem.ID, _ rule: Recurrence?) {
        guard let i = index(of: id), items[i].recurrence != rule else { return }
        change(i) {
            $0.recurrence = rule
            $0.recurrenceDay = nil
        }
        save()
    }

    /// « Ranger dans » : `nil` sort la tâche de son dossier.
    func file(_ id: TodoItem.ID, in folder: Folder.ID?) {
        guard let i = index(of: id), items[i].folderID != folder else { return }
        change(i) { $0.folderID = folder }
        save()
    }

    /// Nouveau dossier, au bout de la barre. Nom vide : rien ; nom déjà pris (majuscules et accents mis à part) :
    /// ce dossier-là.
    @discardableResult
    func addFolder(_ name: String) -> Folder.ID? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        if let existing = folder(named: name) { return existing.id }
        let folder = Folder(name: name, order: (liveFolders.map(\.order).max() ?? -1) + 1, updatedAt: stamp(after: nil))
        liveFolders.append(folder)
        save()
        return folder.id
    }

    /// Nom vide, ou déjà pris par un autre dossier : rien ne change.
    func renameFolder(_ id: Folder.ID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, folder(named: name).map({ $0.id == id }) ?? true,
              let i = liveFolders.firstIndex(where: { $0.id == id }), liveFolders[i].name != name else { return }
        liveFolders[i].updatedAt = stamp(after: liveFolders[i].lastChange)
        liveFolders[i].name = name
        save()
    }

    /// `id` prend la place de `target` dans la barre.
    func moveFolder(_ id: Folder.ID, to target: Folder.ID) {
        var list = folders
        guard let from = list.firstIndex(where: { $0.id == id }),
              let to = list.firstIndex(where: { $0.id == target }), from != to else { return }
        list.insert(list.remove(at: from), at: to)
        for (order, folder) in list.enumerated() {
            if let i = liveFolders.firstIndex(where: { $0.id == folder.id }), liveFolders[i].order != order {
                liveFolders[i].updatedAt = stamp(after: liveFolders[i].lastChange)
                liveFolders[i].order = order
            }
        }
        save()
    }

    /// Ses tâches reviennent dans « Tout » ; ⌘Z rend le dossier et les y range de nouveau.
    func deleteFolder(_ id: Folder.ID) {
        guard let i = liveFolders.firstIndex(where: { $0.id == id }) else { return }
        let folder = liveFolders.remove(at: i)
        let filed = items.indices.filter { items[$0].folderID == id }
        for t in filed {
            items[t].updatedAt = stamp(after: items[t].lastChange)
            items[t].folderID = nil
        }
        undoStack.append(.folder(folder, tasks: filed.map { items[$0].id }))
        buriedFolders.append(buried(folder))
        save()
    }

    /// Fin de saisie : « ! » (un ou plusieurs) = prioritaire, et une date en français (« demain », « lundi »,
    /// « le 20 », « le 25 décembre ») et une récurrence (« tous les jours »), dans n'importe quel ordre ; n'importe où,
    /// `#nom` range la tâche dans ce dossier. Tous sont retirés du titre.
    /// `ending` : fin de titre à garder telle quelle, même si elle ressemble à une date.
    private func parse(_ input: String, keeping ending: String = "") -> (title: String, isPriority: Bool, dueDate: Date?, folder: String?, recurrence: Recurrence?) {
        var title = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let folder = stripFolder(&title)
        let priorityFirst = Self.stripPriority(&title)
        if !ending.isEmpty, title.hasSuffix(ending) { return (title, priorityFirst, nil, folder, nil) }
        // Avant la date, car « chaque lundi » finit comme une date ; après aussi : « Loyer tous les mois le 5 ».
        var recurrence = stripRecurrence(&title)
        let dueDate = stripDueDate(&title)
        recurrence = recurrence ?? stripRecurrence(&title)
        let priorityLast = Self.stripPriority(&title)
        return (title, priorityFirst || priorityLast, dueDate ?? recurrence?.start, folder, recurrence?.rule)
    }

    /// « tous les jours », « toutes les semaines », « chaque mois », ou un jour de la semaine (« tous les lundis ») :
    /// ce jour-là chaque semaine, aujourd'hui compris.
    private func stripRecurrence(_ title: inout String) -> (rule: Recurrence, start: Date?)? {
        let suffix = #/(?i)\s+(?:tou(?:te)?s\s+les|chaque)\s+(jour|semaine|mois|lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche)s?$/#
        guard let match = title.firstMatch(of: suffix) else { return nil }
        title = String(title[..<match.range.lowerBound])
        let word = match.1.lowercased()
        switch word {
        case "jour": return (.daily, nil)
        case "semaine": return (.weekly, nil)
        case "mois": return (.monthly, nil)
        default:
            let today = calendar.startOfDay(for: clock.now())
            let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
            let weekday = (Self.weekdays.firstIndex(of: word) ?? 0) + 1
            return (.weekly, calendar.nextDate(after: yesterday, matching: DateComponents(weekday: weekday), matchingPolicy: .nextTime))
        }
    }

    private static let weekdays = ["dimanche", "lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi"]

    /// `#nom` en début de saisie ou après une espace : un dossier existant, même en plusieurs mots (« #Vie perso »),
    /// sinon le premier nom (lettres, chiffres, « - », « _ ») qui contient une lettre : « ticket #42 » n'en est pas un.
    private func stripFolder(_ title: inout String) -> String? {
        // Le nom le plus long d'abord : « Vie perso » avant « Vie ».
        for folder in liveFolders.sorted(by: { $0.name.count > $1.name.count }) {
            let name = NSRegularExpression.escapedPattern(for: folder.name.folding(options: .diacriticInsensitive, locale: nil))
            // Sans accents, comme `folder(named:)`, à condition que le texte garde sa longueur.
            let plain = title.folding(options: .diacriticInsensitive, locale: nil)
            guard plain.count == title.count,
                  let found = plain.range(of: #"(?i)(?:^|\s+)#"# + name + #"(?![\w-])"#, options: .regularExpression) else { continue }
            let start = title.index(title.startIndex, offsetBy: plain.distance(from: plain.startIndex, to: found.lowerBound))
            let end = title.index(start, offsetBy: plain.distance(from: found.lowerBound, to: found.upperBound))
            title.removeSubrange(start..<end)
            title = title.trimmingCharacters(in: .whitespaces)
            return folder.name
        }
        guard let match = title.matches(of: #/(?:^|\s+)#([\w-]+)/#).first(where: { $0.1.contains(where: \.isLetter) }) else { return nil }
        title.removeSubrange(match.range)
        title = title.trimmingCharacters(in: .whitespaces)
        return String(match.1)
    }

    private static func stripPriority(_ title: inout String) -> Bool {
        guard title.hasSuffix("!") else { return false }
        while title.hasSuffix("!") { title.removeLast() }
        title = title.trimmingCharacters(in: .whitespaces)
        return true
    }

    /// « aujourd'hui », « demain », « après-demain », « lundi » ou « lundi prochain » (le prochain, jamais aujourd'hui),
    /// « semaine prochaine » (son lundi), « dans 3 jours », « le 20 » / « le 1er » (ce mois-ci, sinon le suivant),
    /// « le 25 décembre », « 14 juillet 2028 » ou « 25/12 » (cette année, sinon la suivante), précédé ou non de « pour ».
    /// Le mois de « 25/12 » a deux chiffres : « Boire 3/4 » n'est pas une date.
    private func stripDueDate(_ title: inout String) -> Date? {
        let suffix = #/
            (?i)\s+(?:pour\s+)?(?:
                (?<word>aujourd['’]hui|apr[eè]s-demain|demain|(?:la\s+)?semaine\s+prochaine)
                |(?<weekday>lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche)(?:\s+prochain)?
                |dans\s+(?<count>\d{1,3}|une?)\s+(?<unit>jour|semaine|mois)s?
                |(?:le\s+)?(?<day>\d{1,2})(?:er)?\s+(?<month>janvier|f[eé]vrier|mars|avril|mai|juin|juillet|ao[uû]t|septembre|octobre|novembre|d[eé]cembre)(?:\s+(?<year>\d{4}))?
                |(?:le\s+)?(?<slashDay>\d{1,2})\/(?<slashMonth>\d{2})(?:\/(?<slashYear>\d{4}|\d{2}))?
                |le\s+(?<monthDay>\d{1,2})(?:er)?
            )$
        /#
        guard let match = title.firstMatch(of: suffix) else { return nil }
        let today = calendar.startOfDay(for: clock.now())
        let dueDate: Date?
        if let word = match.word {
            switch word.lowercased().first {
            case "d": dueDate = calendar.date(byAdding: .day, value: 1, to: today)
            case "a" where word.lowercased().hasPrefix("apr"): dueDate = calendar.date(byAdding: .day, value: 2, to: today)
            case "a": dueDate = today
            default: dueDate = calendar.nextDate(after: today, matching: DateComponents(weekday: 2), matchingPolicy: .nextTime)
            }
        } else if let weekday = match.weekday.flatMap({ Self.weekdays.firstIndex(of: $0.lowercased()) }) {
            dueDate = calendar.nextDate(after: today, matching: DateComponents(weekday: weekday + 1), matchingPolicy: .nextTime)
        } else if let count = match.count, let unit = match.unit?.lowercased() {
            let component: Calendar.Component = unit == "jour" ? .day : unit == "mois" ? .month : .weekOfYear
            dueDate = calendar.date(byAdding: component, value: Int(count) ?? 1, to: today)
        } else if let month = match.month.flatMap({ Self.month(named: String($0)) }), let day = match.day.flatMap({ Int($0) }) {
            dueDate = date(day: day, month: month, year: match.year.flatMap { Int($0) }, from: today)
        } else if let day = match.slashDay.flatMap({ Int($0) }), let month = match.slashMonth.flatMap({ Int($0) }) {
            let year = match.slashYear.flatMap { Int($0) }.map { $0 < 100 ? 2000 + $0 : $0 }
            dueDate = date(day: day, month: month, year: year, from: today)
        } else if let day = match.monthDay.flatMap({ Int($0) }), (1...31).contains(day),
                  let yesterday = calendar.date(byAdding: .day, value: -1, to: today) {
            // Les mois sans ce jour (le 31) sont sautés.
            dueDate = calendar.nextDate(after: yesterday, matching: DateComponents(day: day), matchingPolicy: .strict)
        } else {
            dueDate = nil
        }
        if dueDate != nil {
            title = String(title[..<match.range.lowerBound])
        }
        return dueDate
    }

    private static func month(named name: String) -> Int? {
        let months = ["janvier", "fevrier", "mars", "avril", "mai", "juin", "juillet", "aout", "septembre", "octobre",
                      "novembre", "decembre"]
        let name = name.lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "fr_FR"))
        return months.firstIndex(of: name).map { $0 + 1 }
    }

    /// « 25 décembre » : cette année si le jour n'est pas passé, sinon la suivante ; avec l'année, ce jour-là.
    /// Un jour qui n'existe pas (« 31 février », « 24/24 ») ne donne rien.
    private func date(day: Int, month: Int, year: Int?, from today: Date) -> Date? {
        // 2000 est bissextile : le 29 février reste possible.
        guard DateComponents(calendar: calendar, year: year ?? 2000, month: month, day: day).isValidDate else { return nil }
        if let year { return calendar.date(from: DateComponents(year: year, month: month, day: day)) }
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today) else { return nil }
        return calendar.nextDate(after: yesterday, matching: DateComponents(month: month, day: day), matchingPolicy: .strict)
    }

    /// Glisser-déposer : `id` prend la place de `target`. Une tâche ne quitte pas son groupe
    /// (section, date, priorité) : seul l'ordre à l'intérieur du groupe change. Une tâche faite revient dans la liste.
    func move(_ id: TodoItem.ID, to target: TodoItem.ID) {
        uncomplete(id)
        var list = todos
        guard let from = list.firstIndex(where: { $0.id == id }),
              let to = list.firstIndex(where: { $0.id == target }), from != to else { return }
        list.insert(list.remove(at: from), at: to)
        list = list.enumerated()
            .sorted { sortKey($0.element, order: $0.offset) < sortKey($1.element, order: $1.offset) }
            .map(\.element)
        // Mêmes valeurs d'ordre, redistribuées. Deux tâches ajoutées hors ligne sur deux appareils peuvent avoir la même :
        // la suivante est décalée, sinon le déplacement ne se verrait pas.
        var last = Int.min
        for (item, value) in zip(list, todos.map(\.order).sorted()) {
            let order = value > last ? value : last + 1
            last = order
            if let i = index(of: item.id), items[i].order != order {
                items[i].updatedAt = stamp(after: items[i].lastChange)
                items[i].order = order
            }
        }
        save()
    }

    /// Défait la dernière action : la tâche ajoutée s'en va, la tâche revient dans son état d'avant (réinsérée si elle a été supprimée), ou le
    /// dossier supprimé revient avec ses tâches. Le reste ne bouge pas : ni un glisser-déposer fait depuis, ni ce
    /// qu'un autre appareil a changé entre-temps. Ce qui revient est daté de maintenant, pour l'emporter aussi sur l'autre appareil.
    func undo() {
        switch undoStack.popLast() {
        case .added(let id):
            guard let i = index(of: id) else { return }
            tombstones.append(buried(items.remove(at: i)))
        case .task(let before, let after):
            var item = items.first { $0.id == before.id } ?? tombstones.first { $0.id == before.id } ?? before
            func revert<Value: Equatable>(_ field: WritableKeyPath<TodoItem, Value>) {
                if before[keyPath: field] != after[keyPath: field], item[keyPath: field] == after[keyPath: field] {
                    item[keyPath: field] = before[keyPath: field]
                }
            }
            revert(\.title)
            revert(\.completedAt)
            revert(\.isPriority)
            revert(\.dueDate)
            revert(\.folderID)
            revert(\.recurrence)
            revert(\.recurrenceDay)
            item.deletedAt = nil
            item.updatedAt = stamp(after: item.lastChange)
            if let i = index(of: item.id) {
                items[i] = item
            } else {
                tombstones.removeAll { $0.id == item.id }
                items.append(item)
            }
            syncNextOccurrence(of: item)
        case .folder(var folder, let tasks):
            let current = buriedFolders.first { $0.id == folder.id } ?? folder
            folder.updatedAt = stamp(after: current.lastChange)
            buriedFolders.removeAll { $0.id == folder.id }
            liveFolders.removeAll { $0.id == folder.id }
            liveFolders.append(folder)
            // Seulement les tâches restées hors dossier depuis.
            for id in tasks {
                guard let i = index(of: id), items[i].folderID == nil else { continue }
                items[i].updatedAt = stamp(after: items[i].lastChange)
                items[i].folderID = folder.id
            }
        case nil:
            return
        }
        save()
    }

    /// Contenu à sauvegarder chaque jour, `nil` si la liste est vide (ou pas encore téléchargée d'iCloud).
    func backupData() -> Data? {
        items.isEmpty && liveFolders.isEmpty ? nil : try? Persistence.encode(snapshot)
    }

    /// Remet sur la table les tâches d'une sauvegarde qui ont disparu depuis, avec leur dossier. Rien d'autre ne change :
    /// ni les tâches encore là, ni celles qui ont été faites entre-temps. Réponse : le nombre de tâches revenues, que ⌘Z
    /// retire une à une.
    func restore(_ backup: SavedList) -> Int {
        let lost = backup.items.filter { item in
            item.deletedAt == nil && item.completedAt == nil && index(of: item.id) == nil
                && tombstones.first { $0.id == item.id }?.completedAt == nil
        }
        guard !lost.isEmpty else { return 0 }
        for var item in lost {
            if let id = item.folderID, !liveFolders.contains(where: { $0.id == id }) {
                item.folderID = backup.folders.first { $0.id == id && $0.deletedAt == nil }.map(restoreFolder)
            }
            let buriedVersion = tombstones.first { $0.id == item.id }
            tombstones.removeAll { $0.id == item.id }
            item.updatedAt = stamp(after: max(item.lastChange, buriedVersion?.lastChange ?? .distantPast))
            items.append(item)
            undoStack.append(.added(item.id))
        }
        save()
        return lost.count
    }

    /// Dossier supprimé qui revient, sauf si un autre a pris son nom : ce dossier-là.
    private func restoreFolder(_ folder: Folder) -> Folder.ID {
        if let existing = self.folder(named: folder.name) { return existing.id }
        var folder = folder
        let buriedVersion = buriedFolders.first { $0.id == folder.id }
        buriedFolders.removeAll { $0.id == folder.id }
        folder.updatedAt = stamp(after: max(folder.lastChange, buriedVersion?.lastChange ?? .distantPast))
        liveFolders.append(folder)
        return folder.id
    }

    /// Synchronisation iCloud activée ou coupée : la liste change de fichier. En rejoignant un fichier existant
    /// (`merging`), les deux listes sont fusionnées tâche par tâche.
    /// Fichier existant illisible (rien n'est écrasé) ou écriture impossible (accès refusé) : rien ne change,
    /// et la réponse est `false`.
    @discardableResult
    func relocate(to persistence: Persistence, merging: Bool) -> Bool {
        var list = snapshot
        if merging {
            let there: SavedList
            do {
                there = try persistence.read() ?? SavedList()
            } catch {
                NSLog("Doneko : impossible de lire \(persistence.url.path) (\(error))")
                return false
            }
            list = Self.merge(list, there)
        }
        do {
            try persistence.save(list)
        } catch {
            NSLog("Doneko : impossible d'écrire dans \(persistence.url.path) (\(error))")
            return false
        }
        self.persistence = persistence
        if list != snapshot {
            adopt(list)
            undoStack.removeAll()
        }
        return true
    }

    /// Le fichier a été modifié ailleurs (un autre appareil, via iCloud) : il est fusionné tâche par tâche avec la liste,
    /// ainsi que les versions qu'iCloud a mises de côté, et ce qu'on avait changé sans le voir (hors ligne, ou au même
    /// moment) y est réécrit pour l'autre appareil. Notre propre écriture ne compte pas ; fichier absent, pas encore
    /// téléchargé ou illisible : la liste reste telle quelle.
    func reloadIfChangedOnDisk() {
        guard let persistence else { return }
        let conflicts = persistence.conflicts()
        guard let data = try? persistence.currentData(), let theirs = try? Persistence.decode(data),
              data != (try? Persistence.encode(snapshot)) || !conflicts.isEmpty else { return }
        absorb(theirs)
        conflicts.forEach { absorb($0.list) }
        if (try? Persistence.encode(snapshot)) != data, !save() { return }
        persistence.resolve(conflicts.map(\.version))
    }

    /// Au changement de jour, les tâches de « Plus tard » arrivées à échéance passent dans « Aujourd'hui ».
    func refreshDay() {
        let day = calendar.startOfDay(for: clock.now())
        if day != currentDay { currentDay = day }
    }

    /// Vide « Tombé aujourd'hui » : retire les tâches faites avant le dernier passage de l'heure de purge
    /// (minuit par défaut, réglable), et oublie les suppressions de plus de 30 jours.
    func purgeDone(atHour hour: Int = 0) {
        let boundary = purgeBoundary(atHour: hour)
        let purged = items.filter { ($0.completedAt ?? .distantFuture) < boundary }
        guard !purged.isEmpty || tombstones.contains(where: { isForgotten($0) })
                || buriedFolders.contains(where: { isForgotten($0) }) else { return }
        let ids = Set(purged.map(\.id))
        items.removeAll { ids.contains($0.id) }
        tombstones.removeAll { isForgotten($0) }
        buriedFolders.removeAll { isForgotten($0) }
        tombstones += purged.map(buried)
        // Une annulation ne doit ramener aucune version d'une tâche purgée.
        undoStack.removeAll {
            switch $0 {
            case .added(let id): ids.contains(id)
            case .task(let item, _): ids.contains(item.id)
            case .folder: false
            }
        }
        save()
    }

    /// iPhone synchronisé avec le Mac : vide « Tombé aujourd'hui » à l'écran seulement. Les tâches faites avant le
    /// dernier passage de l'heure de purge restent dans le fichier, pour que le Mac les exporte dans Obsidian avant de
    /// les effacer avec `purgeDone`.
    func hideDone(atHour hour: Int = 0) {
        let boundary = purgeBoundary(atHour: hour)
        if boundary != doneSince { doneSince = boundary }
    }

    /// Dernier passage de l'heure de purge (minuit par défaut) : début de la journée de « Tombé aujourd'hui ».
    private func purgeBoundary(atHour hour: Int) -> Date {
        let now = clock.now()
        let boundary = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: now) ?? calendar.startOfDay(for: now)
        return boundary > now ? calendar.date(byAdding: .day, value: -1, to: boundary) ?? boundary : boundary
    }

    /// Ce que l'autre appareil a écrit depuis notre dernière lecture est d'abord fusionné, jamais écrasé.
    /// Fichier présent mais pas encore téléchargé : rien n'est écrit, la prochaine relecture fusionnera puis écrira.
    /// shortcut: les changements faits pendant ce temps sont perdus si l'app est quittée avant ; les écrire à part
    /// si ça arrive.
    @discardableResult
    private func save() -> Bool {
        guard let persistence else { return true }
        do {
            if let data = try persistence.currentData(), let theirs = try? Persistence.decode(data) { absorb(theirs) }
            try persistence.save(snapshot)
            return true
        } catch {
            NSLog("Doneko : sauvegarde impossible (\(error))")
            return false
        }
    }

    /// Ce qu'on écrit dans le fichier : tout, suppressions comprises, toujours dans le même ordre, pour que deux
    /// appareils qui ont la même liste écrivent exactement le même fichier.
    private var snapshot: SavedList {
        SavedList(items: Self.canonical(items + tombstones), folders: Self.canonical(liveFolders + buriedFolders))
    }

    /// Heure d'une modification : à la seconde, comme dans le fichier, pour que les deux appareils comparent les mêmes
    /// valeurs ; et toujours après la version précédente, pour que deux changements dans la même seconde gardent le dernier.
    private func stamp(after previous: Date?) -> Date {
        let now = Date(timeIntervalSince1970: clock.now().timeIntervalSince1970.rounded(.down))
        return previous.map { max(now, $0.addingTimeInterval(1)) } ?? now
    }

    /// Version supprimée, datée de maintenant.
    private func buried<T: Syncable>(_ element: T) -> T {
        var element = element
        element.deletedAt = stamp(after: element.lastChange)
        element.updatedAt = element.deletedAt
        return element
    }

    /// Suppression de plus de 30 jours : l'autre appareil l'a reçue depuis longtemps.
    private func isForgotten(_ element: some Syncable) -> Bool {
        guard let deletedAt = element.deletedAt,
              let limit = calendar.date(byAdding: .day, value: -30, to: clock.now()) else { return false }
        return deletedAt < limit
    }

    /// Fusionne la liste d'un autre appareil avec la nôtre.
    private func absorb(_ theirs: SavedList) {
        let recent = SavedList(
            items: theirs.items.filter { !isForgotten($0) }, folders: theirs.folders.filter { !isForgotten($0) }
        )
        let merged = Self.merge(snapshot, recent)
        if merged != snapshot { adopt(merged) }
    }

    private func adopt(_ list: SavedList) {
        items = list.items.filter { $0.deletedAt == nil }
        tombstones = list.items.filter { $0.deletedAt != nil }
        liveFolders = list.folders.filter { $0.deletedAt == nil }
        buriedFolders = list.folders.filter { $0.deletedAt != nil }
    }

    private static func merge(_ mine: SavedList, _ theirs: SavedList) -> SavedList {
        SavedList(items: merge(mine.items, theirs.items), folders: merge(mine.folders, theirs.folders))
    }

    /// Chaque élément garde sa version la plus récente, suppressions comprises. Un élément absent d'un côté n'est pas
    /// supprimé pour autant : seule une suppression enregistrée (`deletedAt`) le retire.
    private static func merge<T: Syncable>(_ mine: [T], _ theirs: [T]) -> [T] {
        var byID = Dictionary(mine.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for element in theirs {
            byID[element.id] = byID[element.id].map { newer($0, element) } ?? element
        }
        return canonical(Array(byID.values))
    }

    /// La plus récente des deux versions. À la même seconde, un choix arbitraire mais identique sur chaque appareil,
    /// sinon chacun réécrirait la sienne indéfiniment.
    private static func newer<T: Syncable>(_ a: T, _ b: T) -> T {
        if a.lastChange != b.lastChange { return a.lastChange > b.lastChange ? a : b }
        let (x, y) = ((try? Persistence.encode(a)) ?? Data(), (try? Persistence.encode(b)) ?? Data())
        return x.lexicographicallyPrecedes(y) ? b : a
    }

    private static func canonical<T: Syncable>(_ list: [T]) -> [T] {
        list.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    private func folder(named name: String) -> Folder? {
        liveFolders.first { $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }

    private func isIn(_ folder: Folder.ID?, _ item: TodoItem) -> Bool {
        folder == nil || item.folderID == folder
    }

    private func isLater(_ item: TodoItem) -> Bool {
        (item.dueDate ?? .distantPast) > currentDay
    }

    /// « Aujourd'hui » avant « Plus tard », date, priorité, puis ordre.
    private func sortKey(_ item: TodoItem, order: Int? = nil) -> (Date, Int, Int) {
        let day = isLater(item) ? item.dueDate ?? .distantPast : .distantPast
        return (day, item.isPriority ? 0 : 1, order ?? item.order)
    }

    private func index(of id: TodoItem.ID) -> Int? {
        items.firstIndex { $0.id == id }
    }
}
