import SwiftUI

/// Rond « coussinet de patte » : contour Moustache, Mandarine + empreinte au survol, Matcha + coche une fois fait.
/// Plus grand sur l'iPhone (`diameter`), où il n'y a pas de survol.
struct PawPad: View {
    let isChecked: Bool
    var isHovered = false
    var diameter = Theme.Layout.pawPadDiameter

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle()
                .fill(isChecked ? Theme.Palette.matcha : .clear)
            Circle()
                .strokeBorder(strokeColor, lineWidth: Theme.Layout.pawPadStroke)
            if isChecked {
                Image(systemName: "checkmark")
                    .font(.system(size: glyphSize, weight: .bold))
                    .foregroundStyle(Theme.Palette.checkmark)
                    .transition(pop)
            } else if isHovered {
                Image(systemName: "pawprint.fill")
                    .font(.system(size: glyphSize))
                    .foregroundStyle(Theme.Palette.mandarine)
                    .transition(pop)
            }
        }
        .animation(reduceMotion ? nil : .spring(duration: Theme.Motion.padPop, bounce: Theme.Motion.padPopBounce), value: isHovered)
        .frame(width: diameter, height: diameter)
        .contentShape(Circle())
    }

    private var pop: AnyTransition {
        reduceMotion ? .opacity : .scale(scale: Theme.Motion.padPopScale).combined(with: .opacity)
    }

    private var glyphSize: CGFloat { diameter * Theme.Layout.pawPadGlyphRatio }

    private var strokeColor: Color {
        if isChecked { return Theme.Palette.matcha }
        return isHovered ? Theme.Palette.mandarine : Theme.Palette.moustache
    }
}
