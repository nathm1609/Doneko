import SwiftUI

struct Toast: Identifiable, Equatable {
    let id = UUID()
    let message: String
    /// Le chat passe la tête derrière le toast (tâche tombée, sur Mac).
    var showsCat = false
}

/// « Doneko l'a fait tomber · Annuler », en bas du panneau (Mac) ou au-dessus de la saisie (iPhone, plus grand).
struct UndoToast: View {
    let toast: Toast
    var font = Theme.Typography.caption
    var height = Theme.Layout.rowHeight
    let onUndo: () -> Void

    var body: some View {
        HStack(spacing: Theme.Layout.smallSpacing) {
            Text(toast.message)
            Text("·")
                .accessibilityHidden(true)
            Button(action: onUndo) {
                Text("Annuler")
                    .fontWeight(.bold)
                    // Toute la hauteur du toast se touche, pas seulement le mot.
                    .frame(minHeight: height)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
        }
        .font(font)
        .foregroundStyle(Theme.Palette.creme)
        .padding(.horizontal, Theme.Layout.panelPadding)
        // Plus haut si le texte grandit (Dynamic Type sur l'iPhone).
        .frame(minHeight: height)
        .background(Theme.Palette.encre, in: Capsule())
        .background(alignment: .topTrailing) {
            if toast.showsCat { PeekingCat().id(toast.id) }
        }
        .shadow(color: .black.opacity(Theme.Layout.toastShadowOpacity), radius: Theme.Layout.toastShadowRadius, y: Theme.Layout.toastShadowY)
        .onAppear { AccessibilityNotification.Announcement(toast.message).post() }
    }
}

/// Le chat vient voir la tâche tomber : sa tête sort de derrière le toast, ravie, puis se cache. Absent si on réduit les
/// animations.
private struct PeekingCat: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPeeking = false

    var body: some View {
        if !reduceMotion {
            Image("MascotCheer")
                .resizable()
                .scaledToFit()
                .frame(width: Theme.Layout.toastCatSize, height: Theme.Layout.toastCatSize)
                .offset(x: -Theme.Layout.toastCatInset, y: isPeeking ? -Theme.Layout.toastCatPeek : 0)
                // Rangé derrière la capsule, il ne dépasse pas de ses bords arrondis.
                .opacity(isPeeking ? 1 : 0)
                .accessibilityHidden(true)
                .task {
                    try? await Task.sleep(for: .seconds(Theme.Motion.toastCatDelay))
                    withAnimation(.spring(duration: Theme.Motion.toastCatRise, bounce: Theme.Motion.padPopBounce)) { isPeeking = true }
                    try? await Task.sleep(for: .seconds(Theme.Motion.toastCatStay))
                    withAnimation(.easeIn(duration: Theme.Motion.toastCatHide)) { isPeeking = false }
                }
        }
    }
}
