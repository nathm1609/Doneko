import SwiftUI

/// À droite de la barre basse : un problème, sinon la nouvelle version (un clic ouvre les réglages), sinon l'invitation à
/// activer les rappels (un clic ouvre les réglages du Mac).
struct StatusLine: View {
    let problem: String?
    let newVersion: String?
    /// Des tâches datées, mais macOS refuse les notifications.
    let remindersOff: Bool
    let openSettings: () -> Void

    var body: some View {
        if let problem {
            line(problem, icon: "exclamationmark.triangle.fill", color: Theme.Palette.griotte)
        } else if let newVersion {
            line("Doneko \(newVersion) est disponible", icon: "arrow.down.circle.fill", color: Theme.Palette.moustache)
        } else if remindersOff {
            line("Activer les rappels", icon: "bell.slash", color: Theme.Palette.moustache,
                 help: "macOS bloque les notifications de Doneko : ouvrir les réglages du Mac",
                 action: AppStatus.openNotificationSettings)
        }
    }

    private func line(_ text: String, icon: String, color: Color, help: String = "Ouvrir les réglages",
                      action: (() -> Void)? = nil) -> some View {
        Button(action: action ?? openSettings) {
            HStack(spacing: Theme.Layout.smallSpacing) {
                Image(systemName: icon)
                    .accessibilityHidden(true)
                Text(text)
                    .lineLimit(1)
            }
            .font(Theme.Typography.caption)
            .foregroundStyle(color)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .help(help)
    }
}
