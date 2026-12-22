import SwiftUI

/// A single neutral surface for the keyboard, independent of the tool or GIF provider.
struct CXToolPalette {
    let isDark: Bool
    var ink: Color { isDark ? Color(white: 0.09) : .white }
    var well: Color { Color.primary.opacity(isDark ? 0.09 : 0.065) }
    var hairline: Color { Color.primary.opacity(isDark ? 0.14 : 0.10) }
    static let danger = Color(uiColor: .systemRed)

    init(scheme: ColorScheme) { isDark = scheme == .dark }

    var emphasis: LinearGradient {
        let stops = isDark ? [0.98, 0.83] : [0.24, 0.11]
        return LinearGradient(colors: stops.map { Color(white: $0) }, startPoint: .top, endPoint: .bottom)
    }

    // The keyboard's key plane is still mounted underneath. Mask it before
    // compositing any glass, so the letters never bleed through the panel.
    var backdrop: LinearGradient {
        let stops = isDark ? [0.175, 0.10] : [0.955, 0.875]
        return LinearGradient(colors: stops.map { Color(white: $0) }, startPoint: .top, endPoint: .bottom)
    }
}

extension EnvironmentValues {
    // The simulator fixture can exercise the opaque path without changing device settings.
    @Entry var cxOpaqueSurfaces = false
    // False where the keyboard hides its keys under the panel, so iOS's glass shows through.
    @Entry var cxToolBackdrop = true
}

private struct CXGlass<S: Shape>: ViewModifier {
    let shape: S
    let interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.cxOpaqueSurfaces) private var opaque
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        if reduceTransparency || opaque {
            content
                .background(scheme == .dark ? Color(white: 0.31) : .white, in: shape)
                .overlay(shape.stroke(.primary.opacity(contrast == .increased ? 0.55 : 0.22), lineWidth: 1))
        } else if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(interactive), in: shape)
        } else {
            content
                .background(.regularMaterial, in: shape)
                .overlay(shape.stroke(.primary.opacity(contrast == .increased ? 0.5 : 0.12), lineWidth: 0.75))
                .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
        }
    }
}

extension View {
    func cxGlass<S: Shape>(in shape: S, interactive: Bool = true) -> some View {
        modifier(CXGlass(shape: shape, interactive: interactive)).contentShape(shape)
    }

    /// Lightweight surfaces for repeated content. Reserve live glass for controls.
    func cxCard(_ palette: CXToolPalette, radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background {
            shape.fill(Color.white.opacity(palette.isDark ? 0.105 : 0.82))
                .overlay(shape.strokeBorder(.white.opacity(palette.isDark ? 0.12 : 0.88), lineWidth: 0.75))
                .shadow(color: .black.opacity(0.07), radius: 2, y: 1)
        }
        .contentShape(shape)
    }
}

struct CXToolEmpty: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 17) {
            Image(systemName: symbol)
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: 48, height: 48)
                .cxGlass(in: .circle, interactive: false)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            .minimumScaleFactor(0.88)
            .multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: 440)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

struct CXToolEditing: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// All edits stay in a private draft. No first responder, proxy edits, or network suggestions.
struct CXToolInput: View {
    @Binding var text: String
    let placeholder: String
    let submitTitle: String
    let submit: (String) -> Void
    let cancel: () -> Void

    var body: some View {
        CXGIFSearchPad(text: $text, placeholder: placeholder, suggestions: [], submit: submit,
                       cancel: cancel, editorTitle: submitTitle)
            .preference(key: CXToolEditing.self, value: true)
    }
}
