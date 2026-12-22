import SwiftUI

/// The keyboard and simulator fixtures mount this same panel. Only the extension owns
/// the proxy and validates the document/selection before inserting.
struct CXToolPanel: View {
    @State private var action: String
    let fullAccess: Bool
    let selection: String
    let store: CXLibraryStore
    let open: (URL) -> Void
    let insert: (String) -> Bool
    let close: () -> Void
    @State private var editing = false
    @State private var stale = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.cxToolBackdrop) private var drawsBackdrop
    @Namespace private var highlight

    init(action: String, fullAccess: Bool, selection: String, store: CXLibraryStore = CXLibraryStore(),
         open: @escaping (URL) -> Void, insert: @escaping (String) -> Bool, close: @escaping () -> Void) {
        _action = State(initialValue: action)
        self.fullAccess = fullAccess
        self.selection = selection
        self.store = store
        self.open = open
        self.insert = insert
        self.close = close
    }

    private var writing: Bool { action == "ai" || action == "translate" }
    private var palette: CXToolPalette { CXToolPalette(scheme: scheme) }

    private func apply(_ text: String) {
        if !insert(text) { stale = true }
    }

    var body: some View {
        Group {
            if action == "gif" && fullAccess && !stale {
                CXGIFPane(selection: selection, fullAccess: true, insert: apply, close: close)
            } else {
                GeometryReader { geo in
                    VStack(spacing: 0) {
                        if !editing {
                            header(width: geo.size.width)
                                .padding(.horizontal, 8)
                                .frame(height: geo.size.height < 240 ? 42 : 48)
                        }
                        content
                            .id(action)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .transition(.opacity)
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                }
                .onPreferenceChange(CXToolEditing.self) { editing = $0 }
                .tint(Color.primary)
                .sensoryFeedback(.selection, trigger: action)
            }
        }
        .background {
            if drawsBackdrop { Rectangle().fill(palette.backdrop).ignoresSafeArea() }
        }
    }

    @ViewBuilder private var content: some View {
        if stale {
            CXToolEmpty(symbol: "arrow.uturn.backward", title: "The text changed",
                        detail: "Return to your keyboard and select the text again.")
        } else if action == "gif" {
            CXToolEmpty(symbol: "lock", title: "GIF search needs Full Access",
                        detail: "In Settings, open General → Keyboard → Keyboards → CXKeys and allow Full Access.")
        } else if writing {
            if selection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                VStack(spacing: 4) {
                    CXToolEmpty(symbol: "selection.pin.in.out", title: "Select text first",
                                detail: action == "translate" ? "Highlight words in your app, then tap Translate." :
                                    "Highlight a draft in your app, then tap Rewrite to edit or proofread it.")
                    Button("Return to typing", action: close)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(palette.ink)
                        .padding(.horizontal, 18).frame(height: 36)
                        .background(palette.emphasis, in: .capsule)
                        .buttonStyle(CXGIFPressStyle())
                        .padding(.bottom, 14)
                }
            } else {
                CXWritingPane(text: selection, translate: action == "translate", fullAccess: fullAccess, apply: apply)
            }
        } else {
            CXLibraryPanel(action: action, selection: selection, fullAccess: fullAccess, store: store,
                           insert: apply, open: open)
        }
    }

    private var tabs: [CXToolbarAction] {
        if stale || action == "gif" { return [] }
        return writing ? [.ai, .translate] : [.snippets, .links, .clipboard]
    }

    private func header(width: CGFloat) -> some View {
        HStack(spacing: 8) {
            Button(action: close) {
                Text("ABC").font(.system(size: 13, weight: .semibold))
                    .tracking(0.6).foregroundStyle(.primary)
                    .frame(width: 46, height: 34)
                    .cxGlass(in: .capsule)
            }
            .accessibilityLabel("Back to keyboard")
            .accessibilityIdentifier("cx.tool.close")
            if !tabs.isEmpty {
                HStack(spacing: 2) {
                    ForEach(tabs) { tab in
                        tabButton(tab, expanded: width >= (writing ? 340 : 432))
                    }
                }
                .padding(3)
                .background(palette.well, in: .capsule)
                .frame(maxWidth: writing ? 330 : 460)
            }
            if width > 540 || tabs.isEmpty { Spacer(minLength: 0) }
        }
        .buttonStyle(CXGIFPressStyle(scale: 0.97))
    }

    private func tabButton(_ tab: CXToolbarAction, expanded: Bool) -> some View {
        let active = action == tab.rawValue
        let name = switch tab {
        case .snippets: "Snippets"
        case .links: "Quicklinks"
        case .clipboard: "Saved clips"
        case .ai: "Rewrite"
        default: "Translate"
        }
        return Button {
            guard !active else { return }
            withAnimation(reduceMotion ? nil : .spring(duration: 0.28, bounce: 0.12)) { action = tab.rawValue }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: tab.symbol).font(.system(size: 14, weight: .semibold))
                if active || expanded {
                    Text(name).font(.system(size: 13, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.82)
                }
            }
            .foregroundStyle(active ? Color.primary : .secondary)
            .frame(minWidth: 42, maxWidth: expanded || active ? .infinity : 48)
            .frame(height: 32)
            .background {
                if active {
                    Color.clear
                        .cxGlass(in: .capsule, interactive: false)
                        .matchedGeometryEffect(id: "selection", in: highlight)
                }
            }
            .contentShape(.rect)
        }
        .accessibilityLabel(name)
        .accessibilityIdentifier("cx.tool." + tab.rawValue)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
