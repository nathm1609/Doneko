import SwiftUI

/// Liste vide : mascotte endormie qui fait la sieste (vidéo en boucle : elle respire, ses « z » montent), ou contente si
/// tout a été fait aujourd'hui, qui se balance et saute de joie en arrivant. Un clic la fait sauter, ou se tortiller dans
/// son sommeil.
struct EmptyState: View {
    let allDone: Bool
    /// Plus grand sur l'iPhone (Dynamic Type).
    var font = Theme.Typography.caption

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isBreathingIn = false
    @State private var hop: CGFloat = 0
    @State private var wiggle = Angle.zero
    @State private var isCheering = false
    /// Pas du chat qui traverse la table ; `nil` : aucune empreinte.
    @State private var trailStep: Int?

    var body: some View {
        VStack(spacing: Theme.Layout.panelPadding) {
            mascot
                .frame(width: Theme.Layout.mascotSize, height: Theme.Layout.mascotSize)
                .rotationEffect(sway, anchor: .bottom)
                .rotationEffect(wiggle, anchor: .bottom)
                .offset(y: -hop)
                .contentShape(Rectangle())
                .onTapGesture { allDone ? jump() : stir() }
                .accessibilityHidden(true)
                .frame(maxWidth: .infinity)
                .background(alignment: .bottom) { trail }
            Text(allDone ? "Table rase ! Bien joué." : "Plus rien sur la table. Doneko fait la sieste.")
                .font(font)
                .foregroundStyle(Theme.Palette.moustache)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Layout.panelPadding)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: Theme.Motion.breathePeriod).repeatForever(autoreverses: true)) {
                isBreathingIn = true
            }
            if allDone { celebrate() }
        }
        .onChange(of: allDone) { _, done in
            if done { celebrate() }
        }
    }

    /// Endormie : la vidéo de la sieste, ou l'image fixe si on réduit les animations. Contente : son image, et celle de la
    /// joie superposée en fondu le temps d'un saut.
    @ViewBuilder
    private var mascot: some View {
        if allDone {
            ZStack {
                image("MascotContent", shown: !isCheering)
                image("MascotCheer", shown: isCheering)
            }
        } else if !reduceMotion, let nap = Bundle.main.url(forResource: "MascotNap", withExtension: "mov") {
            LoopingVideo(url: nap)
        } else {
            image("MascotAsleep", shown: true)
        }
    }

    /// Contente, la tête se balance d'un côté à l'autre au rythme de la respiration ; immobile si on réduit les animations.
    private var sway: Angle {
        guard allDone, !reduceMotion else { return .zero }
        return isBreathingIn ? Theme.Motion.mascotSwayContent : -Theme.Motion.mascotSwayContent
    }

    private func image(_ name: String, shown: Bool) -> some View {
        Image(name)
            .resizable()
            .scaledToFit()
            .opacity(shown ? 1 : 0)
    }

    /// Empreintes qui traversent la table derrière la mascotte, l'une après l'autre ; les plus anciennes s'effacent.
    private var trail: some View {
        HStack(spacing: 0) {
            ForEach(0..<Theme.Layout.trailPrints, id: \.self) { i in
                let age = (trailStep ?? -1) - i
                Image(systemName: "pawprint.fill")
                    .font(.system(size: Theme.Layout.trailPrintSize))
                    .foregroundStyle(Theme.Palette.mandarine)
                    .rotationEffect(.degrees(90))
                    .offset(y: i.isMultiple(of: 2) ? -Theme.Layout.trailStride : Theme.Layout.trailStride)
                    .opacity(age >= 0 && age < Theme.Motion.trailLength ? Theme.Layout.trailOpacity : 0)
                    .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }

    /// Tout est tombé : le chat traverse la table et saute de joie.
    private func celebrate() {
        jump()
        guard !reduceMotion, trailStep == nil else { return }
        Task {
            for step in 0..<(Theme.Layout.trailPrints + Theme.Motion.trailLength) {
                withAnimation(.easeOut(duration: Theme.Motion.trailStep * 2)) { trailStep = step }
                try? await Task.sleep(for: .seconds(Theme.Motion.trailStep))
            }
            trailStep = nil
        }
    }

    /// Saut de joie, l'air ravi : montée rapide, retombée avec un petit rebond.
    private func jump() {
        guard !reduceMotion else { return }
        Task {
            withAnimation(.easeInOut(duration: Theme.Motion.mascotPoseFade)) { isCheering = true }
            try? await Task.sleep(for: .seconds(Theme.Motion.mascotCheer))
            withAnimation(.easeInOut(duration: Theme.Motion.mascotPoseFade)) { isCheering = false }
        }
        withAnimation(.easeOut(duration: Theme.Motion.mascotHopRise)) {
            hop = Theme.Motion.mascotHopHeight
        } completion: {
            withAnimation(.spring(duration: Theme.Motion.mascotLanding, bounce: Theme.Motion.mascotBounce)) { hop = 0 }
        }
    }

    /// Dérangé pendant sa sieste : il se tortille, puis se rendort.
    private func stir() {
        guard !reduceMotion else { return }
        withAnimation(.easeOut(duration: Theme.Motion.mascotHopRise)) {
            wiggle = Theme.Motion.mascotWiggleAngle
        } completion: {
            withAnimation(.spring(duration: Theme.Motion.mascotLanding, bounce: Theme.Motion.mascotBounce)) { wiggle = .zero }
        }
    }
}
