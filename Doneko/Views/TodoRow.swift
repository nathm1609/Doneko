import AppKit
import SwiftUI

/// Demande venue du clavier : coup de patte (Espace) ou modification (Entrée). Le jeton rend chaque demande unique.
struct RowRequest: Equatable {
    enum Action { case knockOff, edit }
    let id: TodoItem.ID
    let action: Action
    let token = UUID()
}

struct TodoRow: View {
    let item: TodoItem
    /// Sélection clavier (↑/↓).
    let isSelected: Bool
    /// Échéance affichée à droite (section « Plus tard »).
    var showsDueDate = false
    /// Jours de retard, 0 si l'échéance n'est pas passée.
    var daysLate = 0
    /// Nom du dossier, discret au bout de la ligne (dans « Tout »).
    var folderName: String?
    /// Clic droit › « Ranger dans » : les dossiers, et le choix (`nil` : aucun dossier).
    var folders: [Folder] = []
    var onFile: (Folder.ID?) -> Void = { _ in }
    /// Clic droit › « Répéter » (`nil` : jamais).
    var onRepeat: (Recurrence?) -> Void = { _ in }
    /// Clic droit › « Échéance… » : le calendrier du panneau.
    var onPickDate: () -> Void = {}
    /// Clic droit › « Prioritaire ».
    var onPriority: (Bool) -> Void = { _ in }
    let request: RowRequest?
    /// Appelé une fois l'animation « coup de patte » terminée.
    let onComplete: () -> Void
    /// Fin de la modification : le nouveau titre, ou nil si elle a été abandonnée.
    let onEditEnd: (String?) -> Void
    /// Glissement à deux doigts vers la gauche, ou clic droit › « Supprimer ».
    let onDelete: () -> Void

    /// Étapes du coup de patte : coche Matcha → patte qui touche la ligne → chute hors de la table.
    private enum Phase: Int, Comparable {
        case idle, checked, pawed, falling
        static func < (a: Phase, b: Phase) -> Bool { a.rawValue < b.rawValue }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SettingsKey.soundEnabled) private var soundEnabled = false
    @State private var phase = Phase.idle
    /// Début du geste de la patte (images PawPush), au moment où elle entre.
    @State private var pawStart: Date?
    @State private var isHovered = false
    @State private var isPadHovered = false
    @State private var isEditing = false
    @State private var draft = ""
    @FocusState private var isEditFocused: Bool

    var body: some View {
        ZStack(alignment: .leading) {
            row
                .offset(x: phase == .falling && !reduceMotion ? Theme.Motion.fallDistance : 0)
                .rotationEffect(phase == .falling && !reduceMotion ? Theme.Motion.fallRotation : .zero, anchor: .leading)
                .opacity(phase == .falling ? 0 : 1)

            if let pawStart {
                paw(from: pawStart)
            }
        }
        .onChange(of: request) { _, request in
            guard let request, request.id == item.id else { return }
            switch request.action {
            case .knockOff: knockOff()
            case .edit: startEditing()
            }
        }
        .swipeToDelete(isEnabled: !isEditing && phase == .idle, onDelete: onDelete)
    }

    private var row: some View {
        HStack(spacing: Theme.Layout.rowContentSpacing) {
            Button(action: knockOff) {
                PawPad(isChecked: phase >= .checked, isHovered: isPadHovered)
            }
            .buttonStyle(.pressable)
            .onHover { isPadHovered = $0 }
            .accessibilityLabel("Faire tomber « \(item.title) »")

            if isEditing {
                TextField("Modifier la tâche", text: $draft)
                    .textFieldStyle(.plain)
                    .font(Theme.Typography.task)
                    .foregroundStyle(Theme.Palette.encre)
                    .focused($isEditFocused)
                    .onSubmit { finishEditing(saving: true) }
                    .onExitCommand { finishEditing(saving: false) }
                    // Clic ailleurs, ou ligne qui s'en va (autre dossier, calendrier) : la modification est gardée.
                    .onChange(of: isEditFocused) { _, focused in
                        if !focused { finishEditing(saving: true) }
                    }
                    .onDisappear { finishEditing(saving: true) }
            } else {
                HStack(spacing: Theme.Layout.smallSpacing) {
                    if item.isPriority {
                        Circle()
                            .fill(Theme.Palette.sakura)
                            .frame(width: Theme.Layout.priorityDotSize, height: Theme.Layout.priorityDotSize)
                            .accessibilityHidden(true)
                            .transition(reduceMotion ? .opacity : .scale)
                    }
                    Text(item.title)
                        .font(Theme.Typography.task)
                        .foregroundStyle(Theme.Palette.encre)
                        .lineLimit(Theme.Layout.rowTitleLines)
                        .help(item.title)
                        .accessibilityLabel(item.isPriority ? "Prioritaire : \(item.title)" : item.title)
                    if let rule = item.recurrence {
                        Image(systemName: "repeat")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(Theme.Palette.moustache)
                            .accessibilityLabel(rule.label)
                    }
                }
                Spacer(minLength: 0)
                if let details {
                    details.text
                        .font(Theme.Typography.caption)
                        .monospacedDigit()
                        .lineLimit(1)
                        .layoutPriority(1)
                        .accessibilityLabel(details.spoken)
                }
            }
        }
        .padding(.horizontal, Theme.Layout.rowHorizontalPadding)
        .padding(.vertical, Theme.Layout.rowVerticalPadding)
        .frame(minHeight: Theme.Layout.rowHeight)
        .background(
            (isHovered || isSelected) && phase == .idle ? Theme.Palette.coussin : .clear,
            in: RoundedRectangle(cornerRadius: Theme.Layout.rowCornerRadius)
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(count: 2, perform: startEditing)
        .accessibilityAction(named: "Modifier", startEditing)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .contextMenu {
            Button("Modifier", action: startEditing)
            Toggle("Prioritaire", isOn: Binding(get: { item.isPriority }, set: onPriority))
            Button("Échéance…", action: onPickDate)
            Picker("Répéter", selection: Binding(get: { item.recurrence }, set: onRepeat)) {
                Text("Jamais").tag(Recurrence?.none)
                ForEach(Recurrence.allCases, id: \.self) { rule in
                    Text(rule.label).tag(Recurrence?.some(rule))
                }
            }
            if !folders.isEmpty {
                Picker("Ranger dans", selection: Binding(get: { item.folderID }, set: onFile)) {
                    Text("Aucun dossier").tag(Folder.ID?.none)
                    ForEach(folders) { folder in
                        Text(folder.name).tag(Folder.ID?.some(folder.id))
                    }
                }
            }
            Divider()
            Button("Supprimer", role: .destructive, action: onDelete)
        }
    }

    /// Dossier et échéance en une seule étiquette discrète au bout de la ligne : « courses · Sam. 16 janv. ». Un retard
    /// se voit à sa couleur et se lit : « maison · Hier ».
    private var details: (text: Text, spoken: String)? {
        let due = showsDueDate ? item.dueDate?.formatted(.dueDate) : nil
        let label = [folderName, due].compactMap { $0 }
        guard !label.isEmpty || daysLate > 0 else { return nil }
        var text = Text((label + (daysLate > 0 && !label.isEmpty ? [""] : [])).joined(separator: " · "))
            .foregroundStyle(Theme.Palette.moustache)
        var spoken = [folderName.map { "Dossier \($0)" }, due.map { "échéance \($0)" }].compactMap { $0 }
        if daysLate > 0 {
            text = Text("\(text)\(Text(lateLabel).foregroundStyle(Theme.Palette.griotte))")
            spoken.append("en retard, \(lateLabel)")
        }
        return (text, spoken.joined(separator: ", "))
    }

    /// « Hier », « Il y a 5 j », puis la date au-delà d'un mois.
    private var lateLabel: String {
        switch daysLate {
        case 1: "Hier"
        case ...30: "Il y a \(daysLate) j"
        default: item.dueDate?.formatted(.oldDueDate) ?? ""
        }
    }

    /// Patte rousse qui entre par le bord gauche de la ligne (la liste coupe ce qui dépasse), se pose sur le rond, recule
    /// un peu et pousse la tâche hors de la table, en s'effaçant pendant la chute.
    private func paw(from start: Date) -> some View {
        PawPush(start: start)
            .frame(width: Theme.Layout.pawWidth, height: Theme.Layout.pawHeight)
            .offset(x: Theme.Layout.pawReach - Theme.Layout.pawWidth * Theme.Layout.pawRestTip)
            .opacity(phase == .falling ? 0 : 1)
            .accessibilityHidden(true)
    }

    private func knockOff() {
        guard phase == .idle, !isEditing else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        if soundEnabled { Self.pop?.play() }

        if reduceMotion {
            withAnimation(.easeOut(duration: Theme.Motion.reducedMotionFade)) {
                phase = .falling
            } completion: {
                onComplete()
            }
            return
        }

        withAnimation(.easeOut(duration: Theme.Motion.checkFill)) {
            phase = .checked
        } completion: {
            phase = .pawed
            pawStart = .now
            Task {
                try? await Task.sleep(for: .seconds(PawPush.entryDuration))
                withAnimation(.spring(duration: Theme.Motion.fall, bounce: Theme.Motion.springBounce)) {
                    phase = .falling
                } completion: {
                    onComplete()
                }
            }
        }
    }

    /// « Pop » feutré du système (réglage, désactivé par défaut).
    private static let pop: NSSound? = {
        let sound = NSSound(named: "Pop")
        sound?.volume = Theme.Sound.popVolume
        return sound
    }()

    private func startEditing() {
        guard !isEditing, phase == .idle else { return }
        // Le « ! » reste visible pendant la modification : l'effacer retire la priorité.
        draft = item.isPriority ? "\(item.title) !" : item.title
        isEditing = true
        isEditFocused = true
    }

    private func finishEditing(saving: Bool) {
        guard isEditing else { return }
        isEditing = false
        onEditEnd(saving ? draft : nil)
    }
}
