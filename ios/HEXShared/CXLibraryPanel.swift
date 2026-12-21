import SwiftUI

/// The library panel for snippets, quicklinks and saved clips. It sits under the shared top bar.
/// There are no system text fields: input goes through `CXToolInput`, so the host field keeps focus.
/// Accessibility identifiers start with `cx.library.` (see the list at the bottom of this file).
struct CXLibraryPanel: View {
    let action: String
    let selection: String
    let fullAccess: Bool
    let store: CXLibraryStore
    let insert: (String) -> Void
    let open: (URL) -> Void
    @Environment(\.colorScheme) private var scheme

    init(action: String, selection: String, fullAccess: Bool, store: CXLibraryStore,
         insert: @escaping (String) -> Void, open: @escaping (URL) -> Void) {
        self.action = action
        self.selection = selection
        self.fullAccess = fullAccess
        self.store = store
        self.insert = insert
        self.open = open
    }

    var body: some View {
        let palette = CXGIFPalette(tool: action, scheme: scheme)
        Group {
            switch action {
            case "links": CXLinksPanel(fullAccess: fullAccess, store: store, palette: palette,
                                       insert: insert, open: open)
            case "clipboard": CXClipsPanel(fullAccess: fullAccess, store: store, palette: palette, insert: insert)
            default: CXSnippetsPanel(selection: selection, fullAccess: fullAccess, store: store,
                                     palette: palette, insert: insert)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - Snippets (violet)

private struct CXSnippetsPanel: View {
    let selection: String
    let fullAccess: Bool
    let store: CXLibraryStore
    let palette: CXGIFPalette
    let insert: (String) -> Void

    private enum Mode: Equatable { case browse, search, body, trigger(String) }
    @State private var snippets: [CXSnippet] = []
    @State private var folder: String?
    @State private var query = ""
    @State private var draft = ""
    @State private var mode: Mode = .browse
    @State private var notice: String?

    var body: some View {
        Group {
            switch mode {
            case .browse: browse
            case .search:
                VStack(spacing: 4) {
                    resultsStrip
                    CXToolInput(text: $query, placeholder: "Search snippets", submitTitle: "Done",
                                submit: { _ in mode = .browse }, cancel: { query = ""; mode = .browse })
                }
            case .body:
                CXToolInput(text: $draft, placeholder: "Snippet text", submitTitle: "Next",
                            submit: { startTrigger(body: $0) }, cancel: { mode = .browse })
                    .accessibilityIdentifier("cx.library.snippet.bodyInput")
            case .trigger(let text):
                CXToolInput(text: $draft, placeholder: "Trigger, e.g. ;addr", submitTitle: "Save",
                            submit: { save(body: text, trigger: $0) }, cancel: { mode = .browse })
                    .accessibilityIdentifier("cx.library.snippet.triggerInput")
            }
        }
        .onAppear { snippets = store.snippets() }
        .modifier(CXLibraryNotice(text: $notice, palette: palette))
        .sensoryFeedback(.selection, trigger: folder)
        .sensoryFeedback(.success, trigger: snippets.count) { old, new in old > 0 && new > old }
    }

    private var shown: [CXSnippet] { CXLibraryFilter.snippets(snippets, folder: folder, query: query) }

    private var browse: some View {
        VStack(spacing: 6) {
            if !snippets.isEmpty { toolbar }
            if snippets.isEmpty {
                VStack(spacing: 6) {
                    CXToolEmpty(symbol: "text.quote", title: "Your first snippet",
                                detail: "Save a reply, address or signature. Type its shortcut and a space to insert it.",
                                palette: palette)
                    createButtons.padding(.bottom, 6)
                }
            } else if shown.isEmpty {
                CXToolEmpty(symbol: "magnifyingglass", title: "No matches",
                            detail: "Try another folder or search.", palette: palette)
            } else {
                GeometryReader { geo in
                    let rows = geo.size.height >= 146 && shown.count > 1 ? 2 : 1
                    let height = max(1, min(105, (geo.size.height - 6 * CGFloat(rows)) / CGFloat(rows)))
                    let columns = max(1, Int(geo.size.width / 175))
                    let width = max(1, min(240, (geo.size.width - 10) / CGFloat(columns) - 6))
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHGrid(rows: Array(repeating: GridItem(.fixed(height), spacing: 6), count: rows), spacing: 6) {
                            ForEach(shown) { card($0, width: width) }
                        }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 6)
                    }
                    .mask(CXGIFEdgeFade(inset: 8))
                }
            }
        }
        .padding(.top, 6)
    }

    private var toolbar: some View {
        HStack(spacing: 6) {
            CXLibraryKey(symbol: "magnifyingglass", label: "Search snippets", palette: palette,
                         id: "cx.library.snippet.search") { mode = .search }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    let folders = CXLibraryFilter.folders(snippets)
                    if !folders.isEmpty {
                        CXLibraryChip(title: "All", selected: folder == nil, palette: palette) { folder = nil }
                        ForEach(folders, id: \.self) { name in
                            CXLibraryChip(title: name, selected: folder == name, palette: palette) {
                                folder = folder == name ? nil : name
                            }
                        }
                    }
                    if !query.isEmpty {
                        CXLibraryChip(title: "\u{201C}\(query)\u{201D}", selected: true, palette: palette,
                                      symbol: "xmark") { query = "" }
                            .accessibilityLabel("Clear search \(query)")
                    }
                }
            }
            .frame(height: 34)
            .mask(CXGIFEdgeFade(inset: 6))
            CXLibraryKey(symbol: "plus", label: "New snippet", palette: palette, accent: true,
                         id: "cx.library.snippet.new") { startBody() }
        }
        .padding(.horizontal, 8)
    }

    private var createButtons: some View {
        HStack(spacing: 6) {
            if !selection.isEmpty {
                CXLibraryPill(title: "Save selection", symbol: "selection.pin.in.out", palette: palette,
                              id: "cx.library.snippet.fromSelection") { startTrigger(body: selection) }
            }
            if fullAccess && selection.isEmpty {
                CXLibraryPill(title: "Paste as snippet", symbol: "doc.on.clipboard", palette: palette,
                              id: "cx.library.snippet.fromPaste") {
                    if let text = CXLibraryPasteboard.text() { startTrigger(body: text) }
                    else { notice = "No text on the clipboard" }
                }
            }
            CXLibraryPill(title: "Type one", symbol: "keyboard", palette: palette, accent: true,
                          id: "cx.library.snippet.type") { draft = ""; mode = .body }
        }
    }

    private var resultsStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if shown.isEmpty {
                    Text("No matches").font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 8)
                }
                ForEach(shown.prefix(20)) { snippet in
                    Button { use(snippet) } label: {
                        Text(snippet.trigger).font(.subheadline.weight(.semibold)).lineLimit(1)
                            .padding(.horizontal, 12).frame(height: 32).cxGIFCap(palette, radius: 9)
                    }
                    .buttonStyle(CXGIFPressStyle())
                    .accessibilityLabel("Insert \(snippet.trigger): \(snippet.body)")
                }
            }
            .padding(.horizontal, 8)
        }
        .frame(height: 36)
    }

    private func card(_ snippet: CXSnippet, width: CGFloat) -> some View {
        Button { use(snippet) } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(snippet.trigger).font(.caption.weight(.bold).monospaced()).lineLimit(1)
                        .foregroundStyle(palette.ink)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(palette.gradient, in: .capsule)
                    Spacer(minLength: 0)
                    if !snippet.folder.isEmpty {
                        Text(snippet.folder).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Text(snippet.body).font(.footnote).lineLimit(2).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .padding(8)
            .frame(width: width)
            .cxGIFCap(palette, radius: 11)
        }
        .buttonStyle(CXGIFPressStyle(scale: 0.96))
        .accessibilityIdentifier("cx.library.snippet.card")
        .accessibilityLabel("\(snippet.trigger), \(snippet.body)")
        .accessibilityHint("Inserts the snippet")
        .contextMenu {
            Button("Insert", systemImage: "text.insert") { use(snippet) }
            Button("Delete", systemImage: "trash", role: .destructive) { delete(snippet) }
        }
        .accessibilityAction(named: "Delete snippet") { delete(snippet) }
    }

    private func use(_ snippet: CXSnippet) {
        insert(CXLibraryVariables.render(snippet.body) { fullAccess ? CXLibraryPasteboard.text() : nil })
    }

    private func delete(_ snippet: CXSnippet) {
        snippets = store.snippets().filter { $0.id != snippet.id }
        if let folder, !snippets.contains(where: { $0.folder == folder }) { self.folder = nil }
        store.saveSnippets(snippets)
    }

    private func startBody() {
        if !selection.isEmpty { startTrigger(body: selection) } else { draft = ""; mode = .body }
    }

    private func startTrigger(body: String) {
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        draft = CXLibraryDraft.trigger(for: body, existing: snippets)
        mode = .trigger(body)
    }

    private func save(body: String, trigger raw: String) {
        guard let trigger = CXLibraryDraft.cleanTrigger(raw) else {
            notice = "Use a shortcut without spaces"
            return
        }
        snippets = store.snippets()
        guard !snippets.contains(where: { $0.trigger == trigger }) else {
            notice = "That shortcut is already in use"
            return
        }
        query = ""
        snippets.insert(CXSnippet(trigger: trigger, body: body, folder: folder ?? ""), at: 0)
        store.saveSnippets(snippets)
        draft = ""
        mode = .browse
    }
}

// MARK: - Quicklinks (orange)

private struct CXLinksPanel: View {
    let fullAccess: Bool
    let store: CXLibraryStore
    let palette: CXGIFPalette
    let insert: (String) -> Void
    let open: (URL) -> Void
    @State private var links: [CXLink] = []
    @State private var adding = false
    @State private var draft = ""
    @State private var copied: UUID?
    @State private var notice: String?
    @State private var loadingIcon: CXLink?
    @State private var icons: [UUID: UIImage] = [:]

    var body: some View {
        Group {
            if adding {
                CXToolInput(text: $draft, placeholder: "example.com/page", submitTitle: "Add",
                            submit: add, cancel: { adding = false })
                    .accessibilityIdentifier("cx.library.link.input")
            } else if links.isEmpty {
                VStack(spacing: 6) {
                    CXToolEmpty(symbol: "link", title: "No quicklinks yet",
                                detail: "Keep the links you share most, one tap from any field.", palette: palette)
                    HStack(spacing: 6) {
                        if fullAccess {
                            CXLibraryPill(title: "Paste link", symbol: "doc.on.clipboard", palette: palette,
                                          id: "cx.library.link.fromPaste") {
                                if let text = CXLibraryPasteboard.text() { add(text) }
                                else { notice = "No link on the clipboard" }
                            }
                        }
                        CXLibraryPill(title: "Add link", symbol: "plus", palette: palette, accent: true,
                                      id: "cx.library.link.add") { startAdd() }
                    }
                    .padding(.bottom, 6)
                }
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 162), spacing: 6)], spacing: 6) {
                        ForEach(links) { tile($0) }
                        Button { startAdd() } label: {
                            Label("Add", systemImage: "plus").font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.ink)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(palette.gradient, in: .rect(cornerRadius: 11, style: .continuous))
                        }
                        .buttonStyle(CXGIFPressStyle(scale: 0.96))
                        .accessibilityLabel("Add quicklink")
                        .accessibilityIdentifier("cx.library.link.add")
                    }
                    .padding(8)
                }
            }
        }
        .onAppear { links = store.links() }
        .modifier(CXLibraryNotice(text: $notice, palette: palette))
        .task(id: loadingIcon) {
            guard let link = loadingIcon else { return }
            do {
                try await CXSiteIcon.download(link)
                try Task.checkCancellation()
                icons[link.id] = CXSiteIcon.cached(link)
            } catch {
                if !Task.isCancelled { notice = "No website icon available" }
            }
            if !Task.isCancelled { loadingIcon = nil }
        }
    }

    private func startAdd() {
        draft = ""
        adding = true
    }

    private func add(_ raw: String) {
        guard let url = CXLibraryDraft.linkURL(raw) else {
            notice = "Enter a link like example.com"
            return
        }
        links = store.links()
        guard !links.contains(where: { $0.url == url }) else {
            notice = "This link is already saved"
            return
        }
        links.insert(CXLink(title: CXLibraryDraft.linkTitle(url), url: url), at: 0)
        store.saveLinks(links)
        adding = false
    }

    private func delete(_ link: CXLink) {
        if loadingIcon == link { loadingIcon = nil }
        CXSiteIcon.remove(link)
        links = store.links().filter { $0.id != link.id }
        store.saveLinks(links)
    }

    private func copy(_ link: CXLink) {
        CXLibraryPasteboard.copy(link.url)
        copied = link.id
    }

    private func tile(_ link: CXLink) -> some View {
        let name = link.title.isEmpty ? CXLibraryDraft.domain(link.url) : link.title
        return HStack(spacing: 6) {
            Button { insert(link.url) } label: {
                HStack(spacing: 8) {
                    if loadingIcon == link {
                        ProgressView().frame(width: 30, height: 30)
                    } else if let image = icons[link.id] {
                        Image(uiImage: image).resizable().scaledToFit()
                            .frame(width: 30, height: 30).clipShape(.rect(cornerRadius: 8))
                            .accessibilityHidden(true)
                    } else {
                        CXLinkMonogram(link: link)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.78)
                        Text(CXLibraryDraft.domain(link.url)).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Insert \(name), \(link.url)")
            .accessibilityIdentifier("cx.library.link.tile")
            Menu {
                Button("Insert", systemImage: "text.insert") { insert(link.url) }
                if fullAccess { Button("Copy", systemImage: "doc.on.doc") { copy(link) } }
                if let url = link.openableURL { Button("Open", systemImage: "safari") { open(url) } }
                if icons[link.id] != nil {
                    Button("Remove website icon", systemImage: "photo.badge.minus") {
                        icons[link.id] = nil
                        CXSiteIcon.remove(link)
                    }
                } else if fullAccess, CXSiteIcon.address(link.url) != nil {
                    Button("Load icon from website", systemImage: "photo") { loadingIcon = link }
                        .disabled(loadingIcon != nil)
                }
                Button("Delete", systemImage: "trash", role: .destructive) { delete(link) }
            } label: {
                Image(systemName: copied == link.id ? "checkmark" : "ellipsis")
                    .font(.footnote.weight(.semibold))
                    .frame(width: 28, height: 36)
                    .contentShape(.rect)
            }
            .accessibilityLabel("More for \(name)")
            .accessibilityIdentifier("cx.library.link.more")
        }
        .onAppear { icons[link.id] = CXSiteIcon.cached(link) }
        .padding(.leading, 8).padding(.trailing, 2)
        .frame(minHeight: 48)
        .cxGIFCap(palette, radius: 11)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Copy link") { if fullAccess { copy(link) } }
        .accessibilityAction(named: "Open link") { if let url = link.openableURL { open(url) } }
        .accessibilityAction(named: "Delete link") { delete(link) }
    }
}

// MARK: - Clipboard (teal)

private struct CXClipsPanel: View {
    let fullAccess: Bool
    let store: CXLibraryStore
    let palette: CXGIFPalette
    let insert: (String) -> Void
    @State private var clips: [CXClip] = []
    @State private var pinned: Set<UUID> = []
    @State private var confirmClear = false
    @State private var notice: String?

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                if fullAccess {
                    CXLibraryPill(title: "Save clipboard", symbol: "plus", palette: palette, accent: true,
                                  id: "cx.library.clip.save") { save() }
                }
                Spacer(minLength: 0)
                if !clips.isEmpty {
                    Button { clear() } label: {
                        Text(confirmClear ? "Tap to clear all" : "Clear")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(confirmClear ? CXGIFPalette.danger : .secondary)
                            .padding(.horizontal, 12).frame(height: 32)
                            .cxGIFCap(palette, radius: 9)
                    }
                    .buttonStyle(CXGIFPressStyle())
                    .accessibilityIdentifier("cx.library.clip.clear")
                    .accessibilityHint(confirmClear ? "Deletes every saved clip" : "Tap twice to delete every saved clip")
                }
            }
            .padding(.horizontal, 8)
            if !fullAccess && clips.isEmpty {
                CXToolEmpty(symbol: "lock", title: "Full Access needed",
                            detail: "Turn on Full Access in Settings to save the clipboard here.", palette: palette)
            } else if clips.isEmpty {
                CXToolEmpty(symbol: "doc.on.clipboard", title: "Nothing saved",
                            detail: "Clips are kept only when you tap Save clipboard.", palette: palette)
            } else {
                List {
                    ForEach(CXLibraryPins.ordered(clips, pinned: pinned)) { row($0) }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .environment(\.defaultMinListRowHeight, 40)
            }
        }
        .padding(.top, 6)
        .onAppear(perform: reload)
        .modifier(CXLibraryNotice(text: $notice, palette: palette))
        .sensoryFeedback(.selection, trigger: pinned)
        .task(id: confirmClear) {
            guard confirmClear else { return }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { confirmClear = false }
        }
    }

    private func row(_ clip: CXClip) -> some View {
        let isPinned = pinned.contains(clip.id)
        return Button { insert(clip.text) } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: isPinned ? "pin.fill" : "doc.plaintext")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isPinned ? AnyShapeStyle(palette.gradient) : AnyShapeStyle(.secondary))
                    .frame(width: 16).padding(.top, 2)
                Text(clip.text).font(.footnote).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .cxGIFCap(palette, radius: 10)
        }
        .buttonStyle(CXGIFPressStyle(scale: 0.97))
        .listRowInsets(EdgeInsets(top: 3, leading: 8, bottom: 3, trailing: 8))
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .accessibilityIdentifier("cx.library.clip.row")
        .accessibilityLabel((isPinned ? "Pinned clip: " : "Clip: ") + clip.text)
        .accessibilityHint("Inserts the clip")
        .swipeActions(edge: .leading) {
            Button(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin") { togglePin(clip) }
                .tint(palette.trail)
        }
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash", role: .destructive) { delete(clip) }
        }
        .contextMenu {
            Button(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin") { togglePin(clip) }
            if fullAccess { Button("Copy", systemImage: "doc.on.doc") { CXLibraryPasteboard.copy(clip.text) } }
            Button("Delete", systemImage: "trash", role: .destructive) { delete(clip) }
        }
        .accessibilityAction(named: isPinned ? "Unpin" : "Pin") { togglePin(clip) }
        .accessibilityAction(named: "Delete clip") { delete(clip) }
    }

    private func reload() {
        clips = store.clips()
        pinned = CXLibraryPins(store: store).prune(keeping: clips)
    }

    private func save() {
        guard let text = CXLibraryPasteboard.text(), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { notice = "No text on the clipboard"; return }
        confirmClear = false
        store.addClip(text)
        reload()
    }

    private func togglePin(_ clip: CXClip) { pinned = CXLibraryPins(store: store).toggle(clip.id) }

    private func delete(_ clip: CXClip) {
        store.deleteClip(id: clip.id)
        reload()
    }

    private func clear() {
        guard confirmClear else { confirmClear = true; return }
        store.clearClips()
        CXLibraryPins(store: store).clear()
        confirmClear = false
        reload()
    }
}

struct CXLinkMonogram: View {
    let link: CXLink
    var body: some View {
        Text(CXLibraryDraft.monogram(link))
            .font(.system(size: 15, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background(Color(hue: CXLibraryDraft.hue(link.url), saturation: 0.66, brightness: 0.68).gradient,
                        in: .rect(cornerRadius: 8, style: .continuous))
            .accessibilityHidden(true)
    }
}

private struct CXLibraryNotice: ViewModifier {
    @Binding var text: String?
    let palette: CXGIFPalette
    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let text {
                CXGIFBanner(text: text, icon: "info.circle.fill", tint: palette.lead, action: nil)
                    .padding(.top, 4).allowsHitTesting(false)
            }
        }
        .task(id: text) {
            guard let text else { return }
            AccessibilityNotification.Announcement(text).post()
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { self.text = nil }
        }
    }
}

// MARK: - Keys

private struct CXLibraryKey: View {
    let symbol: String
    let label: String
    let palette: CXGIFPalette
    var accent = false
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.subheadline.weight(.semibold))
                .foregroundStyle(accent ? palette.ink : .primary)
                .frame(width: 36, height: 32)
                .background { if accent { RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.gradient) } }
                .cxGIFCap(palette, radius: 9)
        }
        .buttonStyle(CXGIFPressStyle())
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}

private struct CXLibraryChip: View {
    let title: String
    let selected: Bool
    let palette: CXGIFPalette
    var symbol: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title).lineLimit(1)
                if let symbol { Image(systemName: symbol).font(.caption2.weight(.bold)) }
            }
            .font(.subheadline.weight(selected ? .semibold : .regular))
            .foregroundStyle(selected ? palette.ink : .primary)
            .padding(.horizontal, 12).frame(height: 32)
            .background { if selected { RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.gradient) } }
            .cxGIFCap(palette, radius: 9)
        }
        .buttonStyle(CXGIFPressStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("cx.library.snippet.folder")
    }
}

private struct CXLibraryPill: View {
    let title: String
    let symbol: String
    let palette: CXGIFPalette
    var accent = false
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(.subheadline.weight(.semibold)).lineLimit(1)
                .foregroundStyle(accent ? palette.ink : .primary)
                .padding(.horizontal, 14).frame(height: 36)
                .background { if accent { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.gradient) } }
                .cxGIFCap(palette, radius: 10)
        }
        .buttonStyle(CXGIFPressStyle())
        .accessibilityIdentifier(id)
    }
}

// Identifiers: cx.library.snippet.{search,new,folder,card,fromSelection,fromPaste,type,bodyInput,triggerInput}
// cx.library.link.{tile,more,add,fromPaste,input}  cx.library.clip.{save,clear,row}
