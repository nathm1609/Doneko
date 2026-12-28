import SwiftUI

/// Calendrier « Pour quand ? » du panneau : raccourcis (Aujourd'hui, Demain…), puis le mois. Un clic sur un jour en fait
/// l'échéance ; les jours passés ne sont pas proposés. L'iPhone garde le calendrier du système (DueDatePicker).
struct MonthPicker: View {
    let selection: Date?
    let today: Date
    let onPick: (Date) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var month: Date
    /// Sens du dernier changement de mois : les jours arrivent de ce côté.
    @State private var isForward = true
    @State private var hoveredDay: Date?

    init(selection: Date?, today: Date, onPick: @escaping (Date) -> Void) {
        self.selection = selection
        self.today = today
        self.onPick = onPick
        // Échéance passée : le mois d'aujourd'hui, seul utile.
        _month = State(initialValue: MonthGrid.month(of: max(selection ?? today, today)))
    }

    var body: some View {
        VStack(spacing: Theme.Layout.calendarSpacing) {
            HStack(spacing: Theme.Layout.smallSpacing) {
                ForEach(MonthGrid.presets(today: today), id: \.date) { preset in
                    presetChip(preset.title, preset.date)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            header
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(Array("LMMJVSD".enumerated()), id: \.offset) { _, letter in
                        Text(String(letter))
                            .font(Theme.Typography.sectionTitle)
                            .foregroundStyle(Theme.Palette.moustache)
                            .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: Theme.Layout.calendarDaySize)
                .accessibilityHidden(true)
                days
                    .id(month)
                    .transition(slide)
            }
            .clipped()
        }
    }

    private var header: some View {
        let isFirst = month <= MonthGrid.month(of: today)
        return HStack {
            monthButton("chevron.left", "Mois précédent", by: -1)
                .disabled(isFirst)
                .opacity(isFirst ? Theme.Layout.calendarDisabledOpacity : 1)
            Spacer()
            Text(MonthGrid.title(of: month))
                .font(Theme.Typography.calendarMonth)
                .foregroundStyle(Theme.Palette.encre)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            monthButton("chevron.right", "Mois suivant", by: 1)
        }
    }

    /// Toujours six semaines : le panneau ne change pas de hauteur d'un mois à l'autre.
    private var days: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 0) {
            ForEach(MonthGrid.days(of: month), id: \.self, content: dayButton)
        }
    }

    private func dayButton(_ day: Date) -> some View {
        let isSelected = day == selection
        let isPast = day < today
        return Button { onPick(day) } label: {
            Text(String(MonthGrid.calendar.component(.day, from: day)))
                .font(Theme.Typography.task)
                .fontWeight(isSelected ? .semibold : nil)
                .monospacedDigit()
                .foregroundStyle(isSelected ? onMandarine : MonthGrid.month(of: day) == month ? Theme.Palette.encre : Theme.Palette.moustache)
                .opacity(isPast ? Theme.Layout.calendarDisabledOpacity : 1)
                .frame(width: Theme.Layout.calendarDaySize, height: Theme.Layout.calendarDaySize)
                .background {
                    if isSelected {
                        Circle().fill(Theme.Palette.mandarine)
                    } else if hoveredDay == day, !isPast {
                        Circle().fill(Theme.Palette.coussin)
                    }
                }
                // Aujourd'hui : un point sous le chiffre.
                .overlay(alignment: .bottom) {
                    if day == today {
                        Circle()
                            .fill(isSelected ? onMandarine : Theme.Palette.mandarine)
                            .frame(width: Theme.Layout.calendarDotSize, height: Theme.Layout.calendarDotSize)
                            .padding(.bottom, Theme.Layout.calendarDotInset)
                    }
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .disabled(isPast)
        .onHover { isInside in
            if isInside { hoveredDay = day } else if hoveredDay == day { hoveredDay = nil }
        }
        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(MonthGrid.french)))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func presetChip(_ title: String, _ date: Date) -> some View {
        Button { onPick(date) } label: {
            Text(title)
                .font(Theme.Typography.caption)
                .lineLimit(1)
                .foregroundStyle(date == selection ? onMandarine : Theme.Palette.encre)
                .padding(.horizontal, Theme.Layout.calendarChipPadding)
                .frame(height: Theme.Layout.folderChipHeight)
                .background(date == selection ? Theme.Palette.mandarine : Theme.Palette.coussin, in: Capsule())
                // Coussin se détache à peine du fond : un filet dessine la pastille.
                .overlay {
                    Capsule().strokeBorder(Theme.Palette.encre.opacity(Theme.Layout.panelEdgeOpacity), lineWidth: Theme.Layout.focusRingWidth)
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
        .accessibilityAddTraits(date == selection ? .isSelected : [])
    }

    private func monthButton(_ icon: String, _ label: String, by delta: Int) -> some View {
        Button {
            isForward = delta > 0
            withAnimation(reduceMotion ? .easeOut(duration: Theme.Motion.reducedMotionFade)
                          : .spring(duration: Theme.Motion.closeGap, bounce: Theme.Motion.settleBounce)) {
                month = MonthGrid.calendar.date(byAdding: .month, value: delta, to: month) ?? month
            }
        } label: {
            Image(systemName: icon)
                .font(Theme.Typography.calendarMonth)
                .foregroundStyle(Theme.Palette.moustache)
                .frame(width: Theme.Layout.calendarDaySize, height: Theme.Layout.calendarDaySize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .help(label)
        .accessibilityLabel(label)
    }

    /// Texte sombre sur Mandarine dans les deux modes : du blanc n'y serait pas assez lisible.
    private var onMandarine: Color { colorScheme == .dark ? Theme.Palette.creme : Theme.Palette.encre }

    private var slide: AnyTransition {
        reduceMotion ? .opacity : .asymmetric(
            insertion: .move(edge: isForward ? .trailing : .leading).combined(with: .opacity),
            removal: .opacity
        )
    }
}

/// Jours affichés par le calendrier : semaines du lundi au dimanche, textes en français.
enum MonthGrid {
    static let french = Locale(identifier: "fr_FR")

    static var calendar: Calendar {
        var calendar = Calendar.current
        calendar.firstWeekday = 2
        return calendar
    }

    static func month(of date: Date, calendar: Calendar = calendar) -> Date {
        calendar.dateInterval(of: .month, for: date)?.start ?? date
    }

    /// Les 42 jours (six semaines) à partir du lundi de la semaine du 1er.
    static func days(of month: Date, calendar: Calendar = calendar) -> [Date] {
        let first = self.month(of: month, calendar: calendar)
        let lead = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        return (0..<42).compactMap { calendar.date(byAdding: .day, value: $0 - lead, to: first) }
    }

    /// Raccourcis, sans doublon : le dimanche, « Lundi » est déjà « Demain » ; le lundi, c'est « Dans 7 j ».
    static func presets(today: Date, calendar: Calendar = calendar) -> [(title: String, date: Date)] {
        let monday = calendar.nextDate(after: today, matching: DateComponents(weekday: 2), matchingPolicy: .nextTime)
        let all: [(String, Date?)] = [
            ("Aujourd'hui", today), ("Demain", calendar.date(byAdding: .day, value: 1, to: today)),
            ("Dans 7 j", calendar.date(byAdding: .day, value: 7, to: today)), ("Lundi", monday),
        ]
        var presets: [(title: String, date: Date)] = []
        for (title, date) in all {
            if let date, !presets.contains(where: { $0.date == date }) { presets.append((title, date)) }
        }
        return presets.sorted { $0.date < $1.date }
    }

    static func title(of month: Date) -> String {
        let title = month.formatted(.dateTime.month(.wide).year().locale(french))
        return title.prefix(1).uppercased() + title.dropFirst()
    }
}
