import Foundation

/// Élément synchronisé entre appareils (tâche, dossier) : à la fusion, sa version la plus récente gagne, et une
/// suppression reste enregistrée 30 jours (`deletedAt`) pour l'emporter aussi sur l'autre appareil.
protocol Syncable: Identifiable, Codable, Equatable where ID == UUID {
    var updatedAt: Date? { get set }
    var deletedAt: Date? { get set }
    var lastChange: Date { get }
}

enum Recurrence: String, Codable, CaseIterable {
    case daily, weekly, monthly

    var label: String {
        switch self {
        case .daily: "Tous les jours"
        case .weekly: "Toutes les semaines"
        case .monthly: "Tous les mois"
        }
    }

    var unit: Calendar.Component {
        switch self {
        case .daily: .day
        case .weekly: .weekOfYear
        case .monthly: .month
        }
    }
}

extension KeyedDecodingContainer {
    /// Règle qu'on ne connaît pas (écrite par une version plus récente) : tâche sans répétition, plutôt qu'un fichier
    /// entier illisible, mis de côté en `.bak`. Le décodage automatique de `TodoItem` prend cette surcharge, plus précise.
    func decodeIfPresent(_ type: Recurrence.Type, forKey key: Key) throws -> Recurrence? {
        (try? decodeIfPresent(String.self, forKey: key)).flatMap(Recurrence.init(rawValue:))
    }
}

struct TodoItem: Syncable {
    var id = UUID()
    var title: String
    var createdAt: Date
    var completedAt: Date?
    var isPriority = false
    var dueDate: Date?
    var order: Int
    /// Dossier où la tâche est rangée ; `nil`, ou dossier supprimé entre-temps : seulement dans « Tout ».
    var folderID: UUID?
    /// Tâche récurrente : une fois faite, sa suivante attend à la prochaine date.
    var recurrence: Recurrence?
    /// « Tous les mois le 31 » : jour voulu, quand l'échéance a dû s'arrêter à la fin d'un mois plus court.
    var recurrenceDay: Int?
    /// Dernière modification, pour la fusion entre appareils (absente des fichiers de Doneko 1.1).
    var updatedAt: Date?
    /// Tâche supprimée : gardée 30 jours, pour que la suppression l'emporte aussi sur l'autre appareil.
    var deletedAt: Date?

    /// À la fusion, la version la plus récente de la tâche gagne.
    var lastChange: Date { updatedAt ?? completedAt ?? createdAt }
}
