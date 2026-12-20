import SwiftUI

// MARK: - Palette

/// Each kind has its own accent pair: GIFs are coral to violet, stickers mint to sky, memes amber to tangerine.
/// Neutrals come from `.primary` opacity, so the same values work on the dark and light keyboard.
struct CXGIFPalette {
    let lead: Color
    let trail: Color
    /// Text and symbols drawn on the accent gradient.
    let ink: Color
    let well: Color
    let hairline: Color
    let cap: Color
    let isDark: Bool

    static let danger = Color(red: 0.95, green: 0.33, blue: 0.29)

    init(kind: CXGIFKind, scheme: ColorScheme) {
        isDark = scheme == .dark
        switch kind {
        case .gif:
            lead = Color(red: 1.00, green: 0.36, blue: 0.47)
            trail = Color(red: 0.56, green: 0.36, blue: 1.00)
            ink = .white
        case .sticker:
            lead = Color(red: 0.16, green: 0.84, blue: 0.62)
            trail = Color(red: 0.18, green: 0.62, blue: 1.00)
            ink = Color(red: 0.03, green: 0.13, blue: 0.12)
        case .meme:
            lead = Color(red: 1.00, green: 0.73, blue: 0.18)
            trail = Color(red: 1.00, green: 0.44, blue: 0.24)
            ink = Color(red: 0.16, green: 0.08, blue: 0.02)
        }
        well = Color.primary.opacity(isDark ? 0.085 : 0.055)
        hairline = Color.primary.opacity(isDark ? 0.10 : 0.07)
        cap = isDark ? Color.white.opacity(0.12) : Color.white.opacity(0.92)
    }

    var gradient: LinearGradient {
        LinearGradient(colors: [lead, trail], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

// MARK: - Tactile pieces

/// A raised key cap that echoes the keyboard's own keys: lit top edge, soft drop shadow.
struct CXGIFCap: ViewModifier {
    let palette: CXGIFPalette
    let radius: CGFloat

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(palette.cap)
                    .shadow(color: .black.opacity(palette.isDark ? 0.35 : 0.14), radius: 0, y: 1)
                    .overlay {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(
                                LinearGradient(colors: [Color.white.opacity(palette.isDark ? 0.14 : 0.9), .clear],
                                               startPoint: .top, endPoint: .bottom),
                                lineWidth: 0.75
                            )
                    }
            }
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

extension View {
    func cxGIFCap(_ palette: CXGIFPalette, radius: CGFloat) -> some View {
        modifier(CXGIFCap(palette: palette, radius: radius))
    }
}

/// A springy press: dips a little and darkens, like a physical key.
struct CXGIFPressStyle: ButtonStyle {
    var scale: CGFloat = 0.92

    func makeBody(configuration: Configuration) -> some View {
        CXGIFPressBody(configuration: configuration, scale: scale)
    }
}

private struct CXGIFPressBody: View {
    let configuration: ButtonStyleConfiguration
    let scale: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
            .brightness(configuration.isPressed ? -0.05 : 0)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(reduceMotion ? .easeOut(duration: 0.1) : .spring(duration: 0.24, bounce: 0.4),
                       value: configuration.isPressed)
    }
}

/// Fades content out at both horizontal edges so scrolling rows dissolve rather than cut off.
struct CXGIFEdgeFade: View {
    let inset: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                .frame(width: inset)
            Rectangle().fill(.black)
            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: inset)
        }
    }
}

// MARK: - States

/// A shimmering two-row grid that holds the results' shape while the first page loads.
struct CXGIFSkeleton: View {
    let cellWidth: CGFloat
    let cellHeight: CGFloat
    let palette: CXGIFPalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let columns = max(1, Int(ceil(geo.size.width / (cellWidth + CXGIFMetrics.spacing))))
            HStack(alignment: .top, spacing: CXGIFMetrics.spacing) {
                ForEach(0..<columns, id: \.self) { column in
                    VStack(spacing: CXGIFMetrics.spacing) {
                        cell(column * 2)
                        cell(column * 2 + 1)
                    }
                }
            }
            .padding(.horizontal, 2)
            .frame(width: geo.size.width, alignment: .leading)
            .clipped()
        }
        .mask(CXGIFEdgeFade(inset: 8))
        .accessibilityElement()
        .accessibilityLabel("Loading GIFs")
    }

    private func cell(_ index: Int) -> some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(palette.well)
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(palette.gradient)
                    .opacity(0.10)
            }
            .frame(width: cellWidth, height: cellHeight)
            .phaseAnimator(reduceMotion ? [1.0] : [0.45, 1.0]) { view, phase in
                view.opacity(phase)
            } animation: { _ in
                .easeInOut(duration: 0.75).delay(Double(index % 8) * 0.045)
            }
    }
}

/// The end of the strip: loads the next page as soon as it scrolls into view, and on tap.
struct CXGIFMoreTile: View {
    let loading: Bool
    let palette: CXGIFPalette
    let more: () -> Void

    var body: some View {
        Button(action: more) {
            VStack(spacing: 6) {
                ZStack {
                    Circle().fill(palette.gradient).frame(width: 34, height: 34)
                        .shadow(color: palette.lead.opacity(0.4), radius: 6, y: 2)
                    if loading {
                        ProgressView().controlSize(.small).tint(palette.ink)
                    } else {
                        Image(systemName: "arrow.right")
                            .font(.system(size: 14, weight: .heavy))
                            .foregroundStyle(palette.ink)
                    }
                }
                Text(loading ? "Loading" : "More")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(palette.hairline, style: StrokeStyle(lineWidth: 1.25, dash: [4, 4]))
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.well))
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(CXGIFPressStyle(scale: 0.95))
        .onAppear(perform: more)
        .accessibilityLabel(loading ? "Loading more" : "Load more")
    }
}

/// What a section looks like with nothing in it, said in its own words.
struct CXGIFEmptyCard: View {
    let model: CXGIFBrowserModel
    let palette: CXGIFPalette
    let compact: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var content: (icon: String, title: String, detail: String) {
        let noun = model.kind.title.lowercased()
        switch model.section {
        case .favorites:
            return ("heart.fill", "No favorites yet", "Touch and hold a result to save it here.")
        case .recent:
            return ("clock.fill", "No recent picks", "Items you copy appear here when history is on.")
        case .explore:
            return model.query.isEmpty
                ? ("flame.fill", "Nothing trending right now", "Pick a topic or search for something.")
                : ("sparkle.magnifyingglass", "No \(noun) for “\(model.query)”", "Try a shorter word or another topic.")
        }
    }

    var body: some View {
        let content = content
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(palette.gradient.opacity(0.18)).frame(width: compact ? 40 : 52, height: compact ? 40 : 52)
                Image(systemName: content.icon)
                    .font(.system(size: compact ? 17 : 22, weight: .bold))
                    .foregroundStyle(palette.gradient)
                    .phaseAnimator(reduceMotion ? [0.0] : [0.0, -3.0]) { view, lift in
                        view.offset(y: lift)
                    } animation: { _ in .easeInOut(duration: 1.1) }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(content.title)
                    .font(.system(size: compact ? 14 : 15, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                Text(content.detail)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            .lineLimit(2)
            .multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

struct CXGIFErrorCard: View {
    let message: String
    let palette: CXGIFPalette
    let compact: Bool
    let retry: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(CXGIFPalette.danger.opacity(0.15)).frame(width: compact ? 40 : 52, height: compact ? 40 : 52)
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: compact ? 16 : 20, weight: .bold))
                    .foregroundStyle(CXGIFPalette.danger)
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text(message)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                    .lineLimit(compact ? 2 : 3)
                Button(action: retry) {
                    Label("Retry", systemImage: "arrow.clockwise")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(palette.ink)
                        .padding(.horizontal, 14)
                        .frame(height: 30)
                        .background(Capsule().fill(palette.gradient))
                        .shadow(color: palette.lead.opacity(0.4), radius: 6, y: 2)
                }
                .buttonStyle(CXGIFPressStyle())
            }
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A floating capsule over the results for confirmations ("Copied") and recoverable errors.
struct CXGIFBanner: View {
    let text: String
    let icon: String
    let tint: Color
    let action: (title: String, run: () -> Void)?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary)
                .lineLimit(1)
            if let action {
                Button(action.title, action: action.run)
                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                    .foregroundStyle(tint)
                    .buttonStyle(CXGIFPressStyle())
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, action == nil ? 14 : 12)
        .frame(height: 34)
        .background {
            Capsule().fill(.regularMaterial)
                .overlay(Capsule().strokeBorder(Color.primary.opacity(scheme == .dark ? 0.12 : 0.08), lineWidth: 0.75))
                .shadow(color: .black.opacity(scheme == .dark ? 0.45 : 0.16), radius: 12, y: 4)
        }
        .padding(.horizontal, 16)
        .accessibilityElement(children: .contain)
    }
}
