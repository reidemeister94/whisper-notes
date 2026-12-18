import SwiftUI

/// The one place that checks the macOS version for styling. Liquid Glass (macOS 26) goes only on controls that float
/// above content, never on content and never on other glass; macOS 14 and 15 get the standard material instead.
/// Reduce Transparency and Increase Contrast adapt both by themselves.
extension View {
    /// Draws the pre-glass look even on macOS 26: off-screen renders (screenshots) cannot sample a backdrop,
    /// so glass would come out empty there.
    public func withoutGlass(_ disabled: Bool = true) -> some View {
        environment(\.isGlassDisabled, disabled)
    }

    /// A floating control's background: regular glass, or a material with a hairline edge before macOS 26.
    func floatingGlass(in shape: some Shape = Capsule()) -> some View {
        modifier(FloatingGlass(shape: shape))
    }

    /// The window's one primary action: prominent glass tinted with `tint`, or a prominent bordered button.
    func primaryActionStyle(tint: Color) -> some View {
        modifier(PrimaryActionStyle(tint: tint))
    }

    /// Focuses the toolbar search field each time `trigger` changes. Focusing it from code needs macOS 15;
    /// on macOS 14 the field is clicked.
    func searchFocus(trigger: Int) -> some View {
        modifier(SearchFocus(trigger: trigger))
    }
}

private struct GlassDisabledKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var isGlassDisabled: Bool {
        get { self[GlassDisabledKey.self] }
        set { self[GlassDisabledKey.self] = newValue }
    }
}

private struct FloatingGlass<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.isGlassDisabled) private var isGlassDisabled

    func body(content: Content) -> some View {
        if #available(macOS 26, *), !isGlassDisabled {
            content.glassEffect(.regular, in: shape)
        } else {
            content
                .background(.regularMaterial, in: shape)
                .overlay(shape.stroke(.separator, lineWidth: 0.5))
                .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
        }
    }
}

private struct PrimaryActionStyle: ViewModifier {
    let tint: Color
    @Environment(\.isGlassDisabled) private var isGlassDisabled

    func body(content: Content) -> some View {
        if #available(macOS 26, *), !isGlassDisabled {
            content.buttonStyle(.glassProminent).tint(tint)
        } else {
            content.buttonStyle(.borderedProminent).tint(tint)
                .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
        }
    }
}

private struct SearchFocus: ViewModifier {
    let trigger: Int
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content
                .searchFocused($isFocused)
                .onChange(of: trigger) { isFocused = true }
        } else {
            content
        }
    }
}
