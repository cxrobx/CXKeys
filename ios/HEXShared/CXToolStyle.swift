import SwiftUI

extension CXGIFPalette {
    /// Keep the GIF picker's materials, with distinct colors for each tool.
    init(tool: String, scheme: ColorScheme) {
        let base = CXGIFPalette(kind: .gif, scheme: scheme)
        isDark = base.isDark
        well = base.well
        hairline = base.hairline
        cap = base.cap
        let hues: (Double, Double)
        switch tool {
        case "snippets": hues = (0.76, 0.70)
        case "links": hues = (0.075, 0.025)
        case "clipboard": hues = (0.465, 0.535)
        case "ai": hues = (0.66, 0.735)
        case "translate": hues = (0.60, 0.545)
        default:
            lead = base.lead
            trail = base.trail
            ink = base.ink
            return
        }
        lead = Color(hue: hues.0, saturation: isDark ? 0.52 : 0.85,
                     brightness: isDark ? 1 : (tool == "clipboard" ? 0.49 : 0.76))
        trail = Color(hue: hues.1, saturation: isDark ? 0.43 : 0.80,
                      brightness: isDark ? 1 : (tool == "clipboard" ? 0.56 : 0.69))
        ink = isDark ? Color(white: 0.085) : .white
    }
}

struct CXToolEmpty: View {
    let symbol: String
    let title: String
    let detail: String
    let palette: CXGIFPalette

    var body: some View {
        HStack(spacing: 17) {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(palette.gradient.opacity(0.19))
                    .rotationEffect(.degrees(-13)).offset(x: -3, y: -3)
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(palette.gradient)
                    .frame(width: 48, height: 48)
                    .cxGIFCap(palette, radius: 13)
                    .rotationEffect(.degrees(5))
            }
            .frame(width: 48, height: 48)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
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
