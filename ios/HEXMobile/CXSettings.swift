import SwiftUI

struct CXSettings: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink { CXLibrarySettings() } label: {
                        CXSettingsRowLabel(title: "Library", detail: "Snippets, links and clips",
                                           tool: .snippets, symbol: "square.stack.fill",
                                           chips: [.snippets, .links, .clipboard])
                    }.accessibilityIdentifier("cx.library")
                    NavigationLink { CXWritingSettings() } label: {
                        CXSettingsRowLabel(title: "Writing", detail: "Rewrite, proofread, translate",
                                           tool: .ai, symbol: "wand.and.stars", split: .translate)
                    }.accessibilityIdentifier("cx.writing")
                    NavigationLink { CXGIFSettings() } label: {
                        CXSettingsRowLabel(title: "GIF search", detail: "Providers, favorites, recents",
                                           tool: .gif, symbol: "play.rectangle.fill")
                    }.accessibilityIdentifier("cx.gifSettings")
                } header: {
                    Text("Tools")
                } footer: {
                    Text("Select text, then tap AI to rewrite or proofread offline. On narrow keyboards, tap the grid to see every tool.")
                }
                Section {
                    NavigationLink { CXLayoutSettings() } label: {
                        CXSettingsRowLabel(title: "Toolbar and layout", detail: "Order, theme, haptics",
                                           tool: .layout, symbol: "keyboard.fill")
                    }.accessibilityIdentifier("cx.layout")
                    NavigationLink { CXPredictionSettings() } label: {
                        CXSettingsRowLabel(title: "Predictions", detail: "Suggestions and vocabulary",
                                           tool: .predictions, symbol: "text.bubble.fill")
                    }.accessibilityIdentifier("cx.predictions")
                } header: {
                    Text("Typing")
                }
                Section {
                    NavigationLink { CXSyncSettings() } label: {
                        CXSettingsRowLabel(title: "Mac and iCloud", detail: "Sync is optional",
                                           tool: .sync, symbol: "icloud.fill")
                    }.accessibilityIdentifier("cx.sync")
                } footer: {
                    #if CX_PERSONAL
                    if SpeechModelStore.bundledV2 != nil {
                        Text("Parakeet V2 is included for English dictation. Check its status in Settings → Dictation. Allow Full Access to share keyboard settings.")
                    } else {
                        Text("This build uses Apple Speech in the keyboard. Allow Full Access to load your tools when you switch apps.")
                    }
                    #else
                    Text("Your dictation audio stays on this iPhone.")
                    #endif
                }
            }
            .listSectionSpacing(.compact)
            .navigationTitle("Keyboard tools")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Shared settings styling

/// One color identity per keyboard tool, shared by the Keyboard tools hub and its subpages
/// so a tool reads the same everywhere: Library tools reuse the GIF picker's palette.
enum CXSettingsTool: String {
    case layout, predictions, snippets, links, clipboard, ai, translate, gif, sync

    /// Accent pair, top-leading to bottom-trailing.
    func colors(_ scheme: ColorScheme) -> (lead: Color, trail: Color) {
        switch self {
        case .snippets, .links, .clipboard, .ai, .translate, .gif:
            let palette = CXGIFPalette(tool: rawValue, scheme: scheme)
            return (palette.lead, palette.trail)
        case .layout:
            return (Color(red: 0.55, green: 0.60, blue: 0.70), Color(red: 0.33, green: 0.38, blue: 0.48))
        case .predictions:
            return (Color(red: 0.20, green: 0.80, blue: 0.55), Color(red: 0.08, green: 0.60, blue: 0.52))
        case .sync:
            return (Color(red: 0.36, green: 0.76, blue: 1.00), Color(red: 0.20, green: 0.48, blue: 0.96))
        }
    }

    func tint(_ scheme: ColorScheme) -> Color { colors(scheme).trail }

    /// Symbol color on the key face, so contrast holds in light and dark.
    func ink(_ scheme: ColorScheme) -> Color {
        switch self {
        case .snippets, .links, .clipboard, .ai, .translate, .gif:
            CXGIFPalette(tool: rawValue, scheme: scheme).ink
        default:
            .white
        }
    }
}

/// A small raised key cap carrying a tool's symbol: gradient face, lit top edge, a 1 pt drop
/// like the keyboard's own keys. Decorative; the row's text carries the meaning.
struct CXSettingsKey: View {
    let tool: CXSettingsTool
    let symbol: String
    /// Optional second tool shown as a diagonal split, for rows that cover two tools.
    var split: CXSettingsTool?
    var size: CGFloat = 30
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
        let first = tool.colors(scheme)
        ZStack {
            shape.fill(LinearGradient(colors: [first.lead, first.trail], startPoint: .topLeading, endPoint: .bottomTrailing))
            if let split {
                let second = split.colors(scheme)
                shape.fill(LinearGradient(colors: [second.lead, second.trail], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .mask(CXSettingsDiagonal())
            }
            Image(systemName: symbol)
                .font(.system(size: size * 0.5, weight: .semibold))
                .foregroundStyle(tool.ink(scheme))
        }
        .frame(width: size, height: size)
        .overlay {
            shape.strokeBorder(
                LinearGradient(colors: [.white.opacity(0.45), .clear], startPoint: .top, endPoint: .center),
                lineWidth: 0.75)
        }
        .shadow(color: .black.opacity(scheme == .dark ? 0.45 : 0.18), radius: 0, y: 1)
        .shadow(color: first.trail.opacity(scheme == .dark ? 0.25 : 0.2), radius: 3, y: 2)
        .accessibilityHidden(true)
    }
}

private struct CXSettingsDiagonal: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
    }
}

/// A row label for the hub: key cap, title, and a short line naming what's inside.
struct CXSettingsRowLabel: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    let tool: CXSettingsTool
    let symbol: String
    var split: CXSettingsTool?
    var chips: [CXSettingsTool] = []

    var body: some View {
        HStack(spacing: 13) {
            CXSettingsKey(tool: tool, symbol: symbol, split: split)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                HStack(spacing: 5) {
                    if !chips.isEmpty {
                        CXSettingsChips(tools: chips)
                    }
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// Tiny overlapping color dots that preview which tools a row holds.
struct CXSettingsChips: View {
    let tools: [CXSettingsTool]
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: -3) {
            ForEach(tools, id: \.rawValue) { tool in
                let tone = tool.colors(scheme)
                Circle()
                    .fill(LinearGradient(colors: [tone.lead, tone.trail], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 8, height: 8)
                    .overlay(Circle().strokeBorder(Color(uiColor: .secondarySystemGroupedBackground), lineWidth: 1.25))
            }
        }
        .accessibilityHidden(true)
    }
}

extension View {
    /// Gives a subpage its tool's accent for buttons, toggles and selection.
    func cxSettingsTint(_ tool: CXSettingsTool) -> some View {
        modifier(CXSettingsTintModifier(tool: tool))
    }
}

private struct CXSettingsTintModifier: ViewModifier {
    let tool: CXSettingsTool
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content.tint(tool.tint(scheme))
    }
}
