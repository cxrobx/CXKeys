import SwiftUI
import UIKit

/// Expands a snippet trigger right after the user types a space.
@MainActor
enum CXLibraryExpansion {
    /// Call after inserting a space. Returns true when a trigger was replaced.
    @discardableResult
    static func expandIfNeeded(from controller: UIInputViewController) -> Bool {
        let proxy = controller.textDocumentProxy
        let snippets = CXLibraryStore().snippets()
        guard !snippets.isEmpty else { return false }
        let fullAccess = controller.hasFullAccess
        guard let edit = CXExpansionMatcher.edit(
            before: proxy.documentContextBeforeInput,
            snippets: snippets,
            render: { body in
                CXLibraryVariables.render(body) { fullAccess ? CXLibraryPasteboard.text() : nil }
            }
        ) else { return false }
        for _ in 0..<edit.deleteCount { proxy.deleteBackward() }
        proxy.insertText(edit.insertion)
        return true
    }
}

/// Pasteboard access for the library; only call with Full Access.
@MainActor
enum CXLibraryPasteboard {
    static func text() -> String? {
        let board = UIPasteboard.general
        if board.hasStrings, let string = board.string { return string }
        if board.hasURLs, let url = board.url { return url.absoluteString }
        return nil
    }

    static func copy(_ string: String) { UIPasteboard.general.string = string }
}

/// The keyboard's library pane: snippets, quicklinks or clipboard history (~240 pt tall).
/// No text fields: filtering uses folder chips, so nothing steals the host field's focus.
struct CXLibraryPane: View {
    let action: String
    let fullAccess: Bool
    let insert: (String) -> Void

    init(action: String, fullAccess: Bool, insert: @escaping (String) -> Void) {
        self.action = action
        self.fullAccess = fullAccess
        self.insert = insert
    }

    var body: some View {
        Group {
            switch action {
            case "links": CXLinksPane(fullAccess: fullAccess, insert: insert)
            case "clipboard": CXClipsPane(fullAccess: fullAccess, insert: insert)
            default: CXSnippetsPane(fullAccess: fullAccess, insert: insert)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - Snippets

private struct CXSnippetsPane: View {
    let fullAccess: Bool
    let insert: (String) -> Void
    @State private var snippets: [CXSnippet] = []
    @State private var folder: String?

    var body: some View {
        VStack(spacing: 6) {
            let folders = CXLibraryFilter.folders(snippets)
            if !folders.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        CXChip(title: "All", selected: folder == nil) { folder = nil }
                        ForEach(folders, id: \.self) { name in
                            CXChip(title: name, selected: folder == name) { folder = name }
                        }
                    }
                    .padding(.horizontal, 8)
                }
            }
            let shown = CXLibraryFilter.snippets(snippets, folder: folder, query: "")
            if shown.isEmpty {
                CXEmpty(text: "No snippets yet. Add them in the CXKeys app.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(shown) { snippet in
                            CXRowButton(title: snippet.trigger, detail: snippet.body) {
                                insert(CXLibraryVariables.render(snippet.body) {
                                    fullAccess ? CXLibraryPasteboard.text() : nil
                                })
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                }
            }
        }
        .padding(.top, 6)
        .onAppear { snippets = CXLibraryStore().snippets() }
    }
}

// MARK: - Links

private struct CXLinksPane: View {
    let fullAccess: Bool
    let insert: (String) -> Void
    @State private var links: [CXLink] = []
    @State private var anchor = CXResponderAnchor()
    @State private var copied: UUID?

    var body: some View {
        Group {
            if links.isEmpty {
                CXEmpty(text: "No quicklinks yet. Add them in the CXKeys app.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(links) { link in row(link) }
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, 6)
                }
            }
        }
        .background(CXResponderAnchorView(anchor: anchor).frame(width: 0, height: 0))
        .onAppear { links = CXLibraryStore().links() }
    }

    private func row(_ link: CXLink) -> some View {
        HStack(spacing: 6) {
            CXRowButton(title: link.title.isEmpty ? link.url : link.title, detail: link.url) {
                insert(link.url)
            }
            if fullAccess {
                CXIconButton(
                    symbol: copied == link.id ? "checkmark" : "doc.on.doc",
                    label: "Copy link"
                ) {
                    CXLibraryPasteboard.copy(link.url)
                    copied = link.id
                }
            }
            if let url = link.openableURL {
                CXIconButton(symbol: "arrow.up.right.square", label: "Open link") {
                    // The anchor is set once the pane is on screen; the opener also
                    // falls back to the shared application.
                    ContainingAppOpener.open(url, from: anchor.view ?? UIResponder())
                }
            }
        }
    }
}

// MARK: - Clipboard history

private struct CXClipsPane: View {
    let fullAccess: Bool
    let insert: (String) -> Void
    @State private var clips: [CXClip] = []
    @State private var confirmClear = false

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                if fullAccess {
                    Button {
                        if let text = CXLibraryPasteboard.text() { clips = CXLibraryStore().addClip(text) }
                    } label: {
                        Label("Save clipboard", systemImage: "plus")
                            .font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                } else {
                    Text("Turn on Full Access to save the clipboard.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if !clips.isEmpty {
                    Button(confirmClear ? "Tap to confirm" : "Clear", role: .destructive) {
                        if confirmClear {
                            CXLibraryStore().clearClips()
                            clips = []
                            confirmClear = false
                        } else {
                            confirmClear = true
                        }
                    }
                    .font(.subheadline)
                }
            }
            .padding(.horizontal, 8)
            if clips.isEmpty {
                CXEmpty(text: "Nothing saved. Clips are only kept when you save them.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(clips) { clip in
                            HStack(spacing: 6) {
                                CXRowButton(title: clip.text, detail: nil) { insert(clip.text) }
                                CXIconButton(symbol: "trash", label: "Delete clip") {
                                    clips = CXLibraryStore().deleteClip(id: clip.id)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                }
            }
        }
        .padding(.top, 6)
        .onAppear { clips = CXLibraryStore().clips() }
    }
}

// MARK: - Pieces

private struct CXChip: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    selected ? Color.accentColor.opacity(0.2) : Color(uiColor: .secondarySystemFill),
                    in: .capsule
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct CXRowButton: View {
    let title: String
    let detail: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body).lineLimit(1)
                if let detail, !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                Color(uiColor: .secondarySystemFill),
                in: .rect(cornerRadius: 12, style: .continuous)
            )
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

private struct CXIconButton: View {
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body)
                .frame(width: 44, height: 44)
                .background(
                    Color(uiColor: .secondarySystemFill),
                    in: .rect(cornerRadius: 12, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

private struct CXEmpty: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A UIView in the pane's hierarchy, so `ContainingAppOpener` can walk the responder chain.
@MainActor
final class CXResponderAnchor {
    weak var view: UIView?
}

private struct CXResponderAnchorView: UIViewRepresentable {
    let anchor: CXResponderAnchor

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        anchor.view = view
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        anchor.view = uiView
    }
}
