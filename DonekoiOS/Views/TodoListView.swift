import SwiftUI

/// Écran principal : le grand titre « Aujourd'hui » (la date dessous) et le bouton des réglages ; les tâches du jour,
/// « Plus tard » et « Tombé aujourd'hui » ; en bas, au-dessus du clavier, le toast d'annulation, la barre de dossiers
/// et la saisie.
struct TodoListView: View {
    let store: TodoStore
    let sync: FolderSync

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SettingsKey.selectedFolder) private var selectedFolderID = ""
    @AppStorage("doneSectionExpanded") private var isDoneExpanded = true
    /// Le rond grandit avec le texte (Dynamic Type), comme dans `TodoRow`.
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    @State private var text = ""
    @State private var toast: Toast?
    @State private var isShowingSettings = false
    /// Date choisie au calendrier pour la prochaine tâche, et calendrier ouvert (pour elle ou pour une tâche).
    @State private var pickedDate: Date?
    @State private var datePicking: DatePicking?
    @FocusState private var isInputFocused: Bool

    var body: some View {
        let today = store.today(in: folder)
        let later = store.later(in: folder)
        let done = store.done(in: folder)
        // Les tâches du jour suivent le grand titre « Aujourd'hui » : pas de titre de section pour elles.
        List {
            if today.isEmpty {
                // Liste entièrement vide : la mascotte est au centre de l'écran, pas en ligne.
                if !later.isEmpty || !done.isEmpty {
                    EmptyState(allDone: !done.isEmpty, font: Theme.Typography.touchCaption)
                        .plainRow()
                }
            } else {
                rows(today)
            }
            if !later.isEmpty {
                sectionTitle("Plus tard")
                rows(later, showsDueDate: true)
            }
            if !done.isEmpty {
                doneSection(done)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .refreshable { sync.refresh(); sync.check() }
        .overlay {
            if today.isEmpty, later.isEmpty, done.isEmpty {
                EmptyState(allDone: false, font: Theme.Typography.touchCaption)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { topBar }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        .background(Theme.Palette.creme)
        .task(id: toast) {
            guard toast != nil else { return }
            try? await Task.sleep(for: .seconds(Theme.Motion.undoToastDuration))
            withAnimation(motion(.easeOut(duration: Theme.Motion.reducedMotionFade))) { toast = nil }
        }
        .sheet(isPresented: $isShowingSettings) { SettingsView(sync: sync) }
        .sheet(item: $datePicking) { dateSheet($0) }
        .fontDesign(.rounded)
    }

    /// « Aujourd'hui », la date dessous, et sur la même ligne le bouton des réglages. Le titre s'aligne sur le rond
    /// des lignes, le bouton sur le bord du champ de saisie.
    private var topBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 0) {
                Text("Aujourd'hui")
                    .font(Theme.Typography.touchLargeTitle)
                    .foregroundStyle(Theme.Palette.encre)
                    .accessibilityAddTraits(.isHeader)
                Text(store.currentDay, format: .dayTitle)
                    .font(Theme.Typography.touchSubtitle)
                    .foregroundStyle(Theme.Palette.moustache)
            }
            Spacer(minLength: 0)
            Button { isShowingSettings = true } label: {
                Image(systemName: "gearshape")
                    .imageScale(.large)
                    .foregroundStyle(Theme.Palette.moustache)
                    .frame(width: Theme.Layout.touchTarget, height: Theme.Layout.touchTarget)
                    .background(Theme.Palette.coussin, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Réglages")
        }
        .padding(.leading, Theme.Layout.smallSpacing + (Theme.Layout.touchTarget - Theme.Layout.touchPawPadDiameter) / 2 * scale)
        .padding(.trailing, Theme.Layout.panelPadding)
        .padding(.vertical, Theme.Layout.smallSpacing)
        .background(Theme.Palette.creme)
        // Les tâches s'effacent en passant sous l'en-tête, comme sous la barre du bas.
        .background(alignment: .bottom) {
            LinearGradient(colors: [Theme.Palette.creme, Theme.Palette.creme.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: Theme.Layout.scrollEdgeFade)
                .offset(y: Theme.Layout.scrollEdgeFade)
                .allowsHitTesting(false)
        }
    }

    /// Dossier choisi dans la barre, mémorisé sur cet iPhone ; supprimé entre-temps (ou « Tout ») : `nil`.
    private var folder: Folder.ID? {
        store.folders.first { $0.id.uuidString == selectedFolderID }?.id
    }

    private var folderSelection: Binding<Folder.ID?> {
        Binding { folder } set: { selectedFolderID = $0?.uuidString ?? "" }
    }

    private func rows(_ items: [TodoItem], showsDueDate: Bool = false) -> some View {
        ForEach(items) { item in
            TodoRow(
                item: item,
                showsDueDate: showsDueDate,
                folderName: folder == nil ? store.folder(of: item)?.name : nil,
                folders: store.folders,
                onFile: { target in animate { store.file(item.id, in: target) } },
                onPriority: { isPriority in animate { store.setPriority(item.id, isPriority) } },
                onRepeat: { rule in animate { store.setRecurrence(item.id, rule) } },
                onPickDate: { datePicking = .task(item.id) },
                onComplete: { complete(item.id) },
                onEdit: { title in
                    store.edit(item.id, title: title)
                    // Le toast annulerait désormais la modification, pas la chute : on le retire.
                    toast = nil
                },
                onDelete: { delete(item.id) }
            )
            .plainRow()
            .accessibilityAction(named: "Monter") { reorder(item.id, in: items, by: -1) }
            .accessibilityAction(named: "Descendre") { reorder(item.id, in: items, by: 1) }
        }
        // Appui long puis glisser : la tâche change de place dans sa section.
        .onMove { from, to in
            guard let i = from.first else { return }
            // `to` compte encore la ligne déplacée : vers le bas, elle prend la place de celle juste avant.
            store.move(items[i].id, to: items[to > i ? to - 1 : to].id)
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .sectionTitleStyle(scale: scale)
            .accessibilityAddTraits(.isHeader)
            .plainRow()
    }

    /// « Tombé aujourd'hui 3 », repliable par le chevron au bout. Toucher le rond coché remet la tâche sur la table.
    @ViewBuilder
    private func doneSection(_ items: [TodoItem]) -> some View {
        Button {
            animate { isDoneExpanded.toggle() }
        } label: {
            HStack(spacing: Theme.Layout.rowContentSpacing) {
                // Une seule phrase : en très grand texte, le nombre passe à la ligne avec le titre.
                Text("Tombé aujourd'hui ")
                    + Text(items.count, format: .number).monospacedDigit().foregroundStyle(Theme.Palette.moustache)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(Theme.Typography.touchCaption.weight(.semibold))
                    .foregroundStyle(Theme.Palette.moustache)
                    .rotationEffect(isDoneExpanded ? Theme.Layout.disclosureRotation : .zero)
            }
            .sectionTitleStyle(scale: scale)
            .frame(maxWidth: .infinity, minHeight: Theme.Layout.touchTarget, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Tombé aujourd'hui, \(items.count) \(items.count == 1 ? "tâche" : "tâches")")
        .accessibilityValue(isDoneExpanded ? "Déplié" : "Replié")
        .plainRow()

        if isDoneExpanded {
            ForEach(items) { item in
                HStack(spacing: 0) {
                    Button { uncomplete(item.id) } label: {
                        PawPad(isChecked: true, diameter: Theme.Layout.touchPawPadDiameter * scale)
                            .frame(width: Theme.Layout.touchTarget * scale, height: Theme.Layout.touchTarget * scale)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Text(item.title)
                        .font(Theme.Typography.touchBody)
                        .foregroundStyle(Theme.Palette.moustache)
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Fait : \(item.title)")
                .accessibilityAction(named: "Remettre sur la table") { uncomplete(item.id) }
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button(role: .destructive) { delete(item.id) } label: {
                        Label("Supprimer", systemImage: "trash")
                    }
                }
                .plainRow()
            }
        }
    }

    /// À portée de pouce : le toast, les dossiers (où ira la tâche tapée), puis le champ.
    private var bottomBar: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let toast {
                UndoToast(toast: toast, font: Theme.Typography.touchCaption, height: Theme.Layout.touchTarget, onUndo: undo)
                    .padding(.bottom, Theme.Layout.smallSpacing)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
            FolderBar(store: store, selection: folderSelection, onDelete: deleteFolder)
            input
        }
        .padding([.horizontal, .bottom], Theme.Layout.panelPadding)
        .background(Theme.Palette.creme)
        // Les tâches s'effacent en passant sous la barre au lieu d'y être coupées net.
        .background(alignment: .top) {
            LinearGradient(colors: [Theme.Palette.creme.opacity(0), Theme.Palette.creme], startPoint: .top, endPoint: .bottom)
                .frame(height: Theme.Layout.scrollEdgeFade)
                .offset(y: -Theme.Layout.scrollEdgeFade)
                .allowsHitTesting(false)
        }
    }

    /// Le champ, et au bout le bouton calendrier (ou la date choisie) qui ouvre « Pour quand ? ».
    private var input: some View {
        HStack(spacing: Theme.Layout.smallSpacing) {
            TextField(
                "Nouvelle tâche",
                text: $text,
                prompt: Text("Qu'est-ce qu'on fait tomber aujourd'hui ?").foregroundStyle(Theme.Palette.moustache)
            )
            .font(Theme.Typography.touchBody)
            .foregroundStyle(Theme.Palette.encre)
            .focused($isInputFocused)
            .submitLabel(.send)
            .onSubmit {
                withAnimation(motion(.easeOut(duration: Theme.Motion.rowAppear))) {
                    // Le toast annulerait désormais l'ajout, pas l'action affichée : on le retire.
                    if store.add(text, in: folder, due: pickedDate) { toast = nil }
                }
                text = ""
                pickedDate = nil
                // Retour garde le clavier ouvert pour enchaîner les tâches.
                isInputFocused = true
            }

            Button { datePicking = .newTask } label: {
                Group {
                    if let pickedDate {
                        Text(pickedDate, format: .dueDate)
                            .font(Theme.Typography.touchCaption)
                    } else {
                        Image(systemName: "calendar")
                    }
                }
                .frame(minWidth: Theme.Layout.touchTarget, minHeight: Theme.Layout.touchTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.Palette.moustache)
            .accessibilityLabel(pickedDate.map { "Échéance : \($0.formatted(.dueDate))" } ?? "Choisir une date")
        }
        .padding(.leading, Theme.Layout.touchFieldPadding)
        .padding(.trailing, Theme.Layout.smallSpacing)
        .frame(minHeight: Theme.Layout.touchTarget)
        .background(Theme.Palette.coussin, in: Capsule())
    }

    /// « Pour quand ? » : toucher un jour le choisit et referme la feuille.
    private func dateSheet(_ picking: DatePicking) -> some View {
        let task: TodoItem? = if case .task(let id) = picking { store.todos.first { $0.id == id } } else { nil }
        let current = task.map(\.dueDate) ?? pickedDate
        return NavigationStack {
            VStack(alignment: .leading, spacing: Theme.Layout.smallSpacing) {
                if let task {
                    Text(task.title)
                        .font(Theme.Typography.touchBody)
                        .foregroundStyle(Theme.Palette.encre)
                }
                DueDatePicker(selection: current, today: store.currentDay) { pick($0, for: picking) }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.Layout.panelPadding)
            .navigationTitle("Pour quand ?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Sans échéance") { pick(nil, for: picking) }
                        .disabled(current == nil)
                }
                // Valide le jour sélectionné (aujourd'hui s'il n'y avait pas de date) ; balayer la feuille annule.
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { pick(current ?? store.currentDay, for: picking) }
                }
            }
        }
        .presentationDetents([.height(Theme.Layout.datePickerSheetHeight), .large])
        .presentationBackground(Theme.Palette.creme)
        .fontDesign(.rounded)
    }

    private func pick(_ date: Date?, for picking: DatePicking) {
        switch picking {
        case .newTask:
            pickedDate = date
        case .task(let id):
            animate { store.setDueDate(id, date) }
        }
        datePicking = nil
    }

    private func complete(_ id: TodoItem.ID) {
        // Les lignes suivantes remontent combler la place.
        animate {
            store.complete(id)
            toast = Toast(message: "Doneko l'a fait tomber")
        }
    }

    private func uncomplete(_ id: TodoItem.ID) {
        animate {
            store.uncomplete(id)
            toast = nil
        }
    }

    private func delete(_ id: TodoItem.ID) {
        animate {
            store.delete(id)
            toast = Toast(message: "Tâche supprimée")
        }
    }

    private func undo() {
        animate {
            store.undo()
            toast = nil
        }
    }

    private func deleteFolder(_ deleted: Folder) {
        animate {
            store.deleteFolder(deleted.id)
            toast = Toast(message: "Dossier supprimé")
        }
    }

    /// VoiceOver : même effet qu'un appui long puis glisser sur la ligne voisine.
    private func reorder(_ id: TodoItem.ID, in items: [TodoItem], by delta: Int) {
        guard let i = items.firstIndex(where: { $0.id == id }), items.indices.contains(i + delta) else { return }
        animate { store.move(id, to: items[i + delta].id) }
    }

    /// Ressort doux des lignes qui bougent ; fondu de 150 ms si « Réduire les animations » est activé.
    private func animate(_ change: () -> Void) {
        withAnimation(motion(.spring(duration: Theme.Motion.closeGap, bounce: Theme.Motion.springBounce)), change)
    }

    private func motion(_ animation: Animation) -> Animation {
        reduceMotion ? .easeOut(duration: Theme.Motion.reducedMotionFade) : animation
    }
}

private extension View {
    /// Ligne sur le fond Crème, sans séparateur, alignée sur le bord du champ de saisie.
    func plainRow() -> some View {
        listRowBackground(Theme.Palette.creme)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(
                top: 0, leading: Theme.Layout.smallSpacing, bottom: 0, trailing: Theme.Layout.panelPadding
            ))
    }

    /// Titres de section : Encre semi-gras, un peu d'air au-dessus, alignés sur le rond des lignes.
    func sectionTitleStyle(scale: CGFloat) -> some View {
        font(Theme.Typography.touchSectionTitle)
            .foregroundStyle(Theme.Palette.encre)
            .padding(.top, Theme.Layout.touchSectionGap)
            .padding(.leading, (Theme.Layout.touchTarget - Theme.Layout.touchPawPadDiameter) / 2 * scale)
    }
}

private extension FormatStyle where Self == Date.FormatStyle {
    static var dayTitle: Date.FormatStyle {
        var style = Date.FormatStyle.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "fr_FR"))
        style.capitalizationContext = .beginningOfSentence
        return style
    }
}
