import AVFoundation
import SwiftUI

/// Une tâche sur l'iPhone. Toucher le rond : coup de patte. Toucher le texte : modifier. Balayer vers la gauche :
/// supprimer. Appui long : « Prioritaire », « Ranger dans », « Supprimer ».
struct TodoRow: View {
    let item: TodoItem
    /// Échéance affichée à droite (section « Plus tard »).
    var showsDueDate = false
    /// Nom du dossier, discret au bout de la ligne (dans « Tout »).
    var folderName: String?
    /// Appui long › « Ranger dans » : les dossiers, et le choix (`nil` : aucun dossier).
    var folders: [Folder] = []
    var onFile: (Folder.ID?) -> Void = { _ in }
    var onPriority: (Bool) -> Void = { _ in }
    /// Appui long › « Répéter » (`nil` : jamais).
    var onRepeat: (Recurrence?) -> Void = { _ in }
    /// Appui long › « Échéance… » : le calendrier « Pour quand ? ».
    var onPickDate: () -> Void = {}
    /// Appelé une fois l'animation « coup de patte » terminée.
    let onComplete: () -> Void
    /// Fin de la modification : le nouveau titre (le store ignore un titre vide ou inchangé).
    let onEdit: (String) -> Void
    let onDelete: () -> Void

    /// Étapes du coup de patte : coche Matcha → patte qui touche la ligne → chute hors de la table.
    private enum Phase: Int, Comparable {
        case idle, checked, pawed, falling
        static func < (a: Phase, b: Phase) -> Bool { a.rawValue < b.rawValue }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage(SettingsKey.soundEnabled) private var soundEnabled = false
    /// Le rond et la patte grandissent avec le texte (Dynamic Type).
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    @State private var phase = Phase.idle
    /// Début du geste de la patte (images PawPush), au moment où elle entre.
    @State private var pawStart: Date?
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
        // Vibration légère au moment où la coche se remplit.
        .sensoryFeedback(.impact(weight: .light), trigger: phase > .idle)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive, action: onDelete) {
                Label("Supprimer", systemImage: "trash")
            }
        }
        .contextMenu { menu }
    }

    private var row: some View {
        HStack(spacing: 0) {
            Button(action: knockOff) {
                PawPad(isChecked: phase >= .checked, diameter: Theme.Layout.touchPawPadDiameter * scale)
                    .frame(width: Theme.Layout.touchTarget * scale, height: Theme.Layout.touchTarget * scale)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Faire tomber « \(item.title) »")

            if isEditing {
                TextField("Modifier la tâche", text: $draft)
                    .font(Theme.Typography.touchBody)
                    .foregroundStyle(Theme.Palette.encre)
                    .focused($isEditFocused)
                    .submitLabel(.done)
                    .onSubmit(finishEditing)
                    // Toucher ailleurs garde la modification : retaper au doigt coûte plus cher qu'au clavier du Mac.
                    .onChange(of: isEditFocused) { _, focused in
                        if !focused { finishEditing() }
                    }
            } else {
                // Très grand texte : dossier et échéance passent sous le titre au lieu de l'écraser.
                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Layout.smallSpacing))
                    : AnyLayout(HStackLayout(spacing: Theme.Layout.rowContentSpacing))
                layout {
                    HStack(spacing: Theme.Layout.smallSpacing) {
                        if item.isPriority {
                            Circle()
                                .fill(Theme.Palette.sakura)
                                .frame(width: Theme.Layout.priorityDotSize * scale, height: Theme.Layout.priorityDotSize * scale)
                                .accessibilityHidden(true)
                        }
                        Text(item.title)
                            .font(Theme.Typography.touchBody)
                            .foregroundStyle(Theme.Palette.encre)
                            .accessibilityLabel(item.isPriority ? "Prioritaire : \(item.title)" : item.title)
                        if let rule = item.recurrence {
                            Image(systemName: "repeat")
                                .font(Theme.Typography.touchCaption)
                                .foregroundStyle(Theme.Palette.moustache)
                                .accessibilityLabel(rule.label)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: Theme.Layout.rowContentSpacing) {
                        if let folderName {
                            Text(folderName)
                                .lineLimit(1)
                                .accessibilityLabel("Dossier \(folderName)")
                        }
                        if showsDueDate, let dueDate = item.dueDate {
                            Text(dueDate, format: .dueDate)
                        }
                    }
                    .font(Theme.Typography.touchCaption)
                    .foregroundStyle(Theme.Palette.moustache)
                }
                .padding(.vertical, Theme.Layout.smallSpacing)
                .frame(minHeight: Theme.Layout.touchTarget * scale)
                .contentShape(Rectangle())
                .onTapGesture(perform: startEditing)
                // Une seule chose lue par VoiceOver : titre, dossier, échéance, et l'action « Modifier ».
                .accessibilityElement(children: .combine)
                .accessibilityAction(named: "Modifier", startEditing)
            }
        }
    }

    @ViewBuilder
    private var menu: some View {
        Toggle(isOn: Binding(get: { item.isPriority }, set: onPriority)) {
            Label("Prioritaire", systemImage: "exclamationmark")
        }
        Button(action: onPickDate) {
            Label("Échéance…", systemImage: "calendar")
        }
        Picker(selection: Binding(get: { item.recurrence }, set: onRepeat)) {
            Text("Jamais").tag(Recurrence?.none)
            ForEach(Recurrence.allCases, id: \.self) { rule in
                Text(rule.label).tag(Recurrence?.some(rule))
            }
        } label: {
            Label("Répéter", systemImage: "repeat")
        }
        .pickerStyle(.menu)
        if !folders.isEmpty {
            Picker(selection: Binding(get: { item.folderID }, set: onFile)) {
                Text("Aucun dossier").tag(Folder.ID?.none)
                ForEach(folders) { folder in
                    Text(folder.name).tag(Folder.ID?.some(folder.id))
                }
            } label: {
                Label("Ranger dans", systemImage: "folder")
            }
            .pickerStyle(.menu)
        }
        Divider()
        Button(role: .destructive, action: onDelete) {
            Label("Supprimer", systemImage: "trash")
        }
    }

    /// Patte rousse qui entre par le bord gauche de l'écran, se pose sur le rond, recule un peu et pousse la tâche hors de
    /// la table, en s'effaçant pendant la chute.
    private func paw(from start: Date) -> some View {
        PawPush(start: start)
            .frame(width: Theme.Layout.touchPawWidth * scale, height: Theme.Layout.touchPawHeight * scale)
            .offset(x: (Theme.Layout.touchPawReach - Theme.Layout.touchPawWidth * Theme.Layout.pawRestTip) * scale)
            .opacity(phase == .falling ? 0 : 1)
            .accessibilityHidden(true)
    }

    private func knockOff() {
        guard phase == .idle, !isEditing else { return }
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

    /// « Pop » feutré (réglage, désactivé par défaut), muet quand l'iPhone est en silencieux.
    private static let pop: AVAudioPlayer? = {
        try? AVAudioSession.sharedInstance().setCategory(.ambient)
        guard let url = Bundle.main.url(forResource: "Pop", withExtension: "wav"),
              let player = try? AVAudioPlayer(contentsOf: url) else { return nil }
        player.volume = Theme.Sound.popVolume
        player.prepareToPlay()
        return player
    }()

    private func startEditing() {
        guard !isEditing, phase == .idle else { return }
        // Le « ! » reste visible pendant la modification : l'effacer retire la priorité.
        draft = item.isPriority ? "\(item.title) !" : item.title
        isEditing = true
        isEditFocused = true
    }

    private func finishEditing() {
        guard isEditing else { return }
        isEditing = false
        onEdit(draft)
    }
}
