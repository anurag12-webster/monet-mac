import SwiftUI

/// How things move here: like water. Paint washes in,
/// pages surface, and whatever lands bobs once before it rests.

/// A pale stroke of the pond that flows in from the left under the pointer.
struct Wash: View {
    var shown: Bool
    @Environment(\.tokens) private var tokens
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Paint(.sky)
            .opacity(tokens.isDark ? 0.13 : 0.3)
            .mask(alignment: .leading) {
                Rectangle().scaleEffect(x: shown || reduceMotion ? 1 : 0.35, anchor: .leading)
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
            .opacity(shown ? 1 : 0)
            .animation(Motion.quick, value: shown)
            .allowsHitTesting(false)
    }
}

/// Rocks like a flower something has just settled on, then rests.
private struct Bob: ViewModifier {
    let trigger: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if reduceMotion {
            content
        } else {
            content.keyframeAnimator(initialValue: 0.0, trigger: trigger) { view, angle in
                view.rotationEffect(.degrees(angle), anchor: .bottom)
            } keyframes: { _ in
                CubicKeyframe(trigger ? -17 : 0, duration: 0.18)
                CubicKeyframe(trigger ? 11 : 0, duration: 0.24)
                CubicKeyframe(trigger ? -5 : 0, duration: 0.24)
                CubicKeyframe(0, duration: 0.3)
            }
        }
    }
}

/// A new page surfaces gently. The old one is already gone, so nothing overlaps.
private struct Surface: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var up = false

    func body(content: Content) -> some View {
        content
            .opacity(up || reduceMotion ? 1 : 0)
            .offset(y: up || reduceMotion ? 0 : 7)
            .onAppear { withAnimation(.easeOut(duration: 0.28)) { up = true } }
    }
}

extension View {
    func bob(when trigger: Bool) -> some View { modifier(Bob(trigger: trigger)) }

    func surfaces() -> some View { modifier(Surface()) }
}
