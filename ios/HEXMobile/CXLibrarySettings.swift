import SwiftUI
import UIKit

/// CXKeys library settings: snippets (with folders and search), quicklinks and the
/// explicit clipboard history. Everything is saved to the App Group for the keyboard and Mac sync.
struct CXLibrarySettings: View {
    private enum Section: String, CaseIterable, Identifiable {
        case snippets = "Snippets", links = "Quicklinks", clips = "Clipboard"
        var id: String { rawValue }
        var tool: CXSettingsTool {
            switch self {
            case .snippets: .snippets
            case .links: .links
            case .clips: .clipboard
            }
        }
    }

    @State private var section: Section = .snippets
    @State private var query = ""
    @State private var folder: String?
    @State private var snippets: [CXSnippet] = []
    @State private var links: [CXLink] = []
    @State private var clips: [CXClip] = []
    @State private var editingSnippet: CXSnippet?
    @State private var editingLink: CXLink?
    @State private var pinned = Set<UUID>()
    @Environment(\.scenePhase) private var scenePhase
    @State private var confirmClear = false
    @Environment(\.openURL) private var openURL

    private let store = CXLibraryStore()

    var body: some View {
        List {
            Picker("Library", selection: $section) {
                ForEach(Section.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())

            switch section {
            case .snippets: snippetRows
            case .links: linkRows
            case .clips: clipRows
            }
        }
        .navigationTitle("Library")
        .cxSettingsTint(section.tool)
        .animation(.easeOut(duration: 0.2), value: section)
        .searchable(text: $query, prompt: "Search")
        .toolbar { toolbar }
        .onAppear(perform: reload)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { reload() }
        }
        .sheet(item: $editingSnippet) { snippet in
            CXSnippetEditor(snippet: snippet, folders: CXLibraryFilter.folders(snippets),
                             used: Set(snippets.filter { $0.id != snippet.id }.map(\.trigger))) { saved in
                upsert(saved)
            }
        }
        .sheet(item: $editingLink) { link in
            CXLinkEditor(link: link) { saved in upsert(saved) }
        }
        .confirmationDialog("Clear clipboard history?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear all", role: .destructive) {
                store.clearClips()
                clips = []
                pinned = []
            }
        }
    }

    // MARK: Snippets

    @ViewBuilder private var snippetRows: some View {
        let folders = CXLibraryFilter.folders(snippets)
        if !folders.isEmpty {
            SwiftUI.Section {
                Picker("Folder", selection: $folder) {
                    Text("All").tag(String?.none)
                    ForEach(folders, id: \.self) { Text($0).tag(String?.some($0)) }
                }
            }
        }
        let shown = CXLibraryFilter.snippets(snippets, folder: folder, query: query)
        SwiftUI.Section {
            if shown.isEmpty {
                if snippets.isEmpty {
                    Button { editingSnippet = CXSnippet(trigger: "", body: "") } label: {
                        CXSettingsRowLabel(title: "Add a snippet", detail: "Type a shortcut and a space to expand it",
                                           tool: .snippets, symbol: "plus")
                    }
                } else { Text("No matches").foregroundStyle(.secondary) }
            }
            ForEach(shown) { snippet in
                Button { editingSnippet = snippet } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(snippet.trigger).font(.body.monospaced())
                            Spacer()
                            if !snippet.folder.isEmpty {
                                Text(snippet.folder).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Text(snippet.body).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                .tint(.primary)
                .swipeActions {
                    Button("Delete", role: .destructive) { deleteSnippet(snippet.id) }
                }
            }
        } footer: {
            Text("Variables: \(CXLibraryVariables.help). {clipboard} needs Full Access in the keyboard.")
        }
    }

    // MARK: Links

    @ViewBuilder private var linkRows: some View {
        let shown = CXLibraryFilter.links(links, query: query)
        SwiftUI.Section {
            if shown.isEmpty {
                if links.isEmpty {
                    Button { editingLink = CXLink(title: "", url: "https://") } label: {
                        CXSettingsRowLabel(title: "Add a quicklink", detail: "Keep a website one tap away",
                                           tool: .links, symbol: "link")
                    }
                } else { Text("No matches").foregroundStyle(.secondary) }
            }
            ForEach(shown) { link in
                Button { editingLink = link } label: {
                    HStack(spacing: 12) {
                        if let icon = CXSiteIcon.cached(link) {
                            Image(uiImage: icon).resizable().scaledToFit()
                                .frame(width: 30, height: 30).clipShape(.rect(cornerRadius: 8))
                        } else { CXLinkMonogram(link: link) }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(link.title.isEmpty ? link.url : link.title)
                            Text(link.url).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                .tint(.primary)
                .contextMenu {
                    Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = link.url }
                    if let url = link.openableURL {
                        Button("Open", systemImage: "arrow.up.right.square") { openURL(url) }
                    }
                }
                .swipeActions {
                    Button("Delete", role: .destructive) { deleteLink(link.id) }
                }
            }
        }
    }

    // MARK: Clips

    @ViewBuilder private var clipRows: some View {
        SwiftUI.Section {
            Button("Save current clipboard", systemImage: "plus") {
                if let text = UIPasteboard.general.string { clips = store.addClip(text) }
            }
        } footer: {
            Text("Clips are saved only when you choose to, here or from the keyboard. Up to \(CXLibraryStore.clipLimit).")
        }
        let shown = CXLibraryFilter.clips(clips, query: query)
        if !shown.isEmpty {
            SwiftUI.Section {
                ForEach(CXLibraryPins.ordered(shown, pinned: pinned)) { clip in
                    let isPinned = pinned.contains(clip.id)
                    Label {
                        Text(clip.text).lineLimit(3).textSelection(.enabled)
                    } icon: {
                        Image(systemName: isPinned ? "pin.fill" : "doc.plaintext")
                            .foregroundStyle(isPinned ? Color.accentColor : Color.secondary)
                    }
                        .swipeActions(edge: .leading) {
                            Button(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin") {
                                pinned = CXLibraryPins(store: store).toggle(clip.id)
                            }
                        }
                        .contextMenu {
                            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = clip.text }
                        }
                        .swipeActions {
                            Button("Delete", role: .destructive) { clips = store.deleteClip(id: clip.id) }
                        }
                }
                Button("Clear all", role: .destructive) { confirmClear = true }
            }
        }
    }

    // MARK: Toolbar and saving

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            switch section {
            case .snippets:
                Button("Add snippet", systemImage: "plus") {
                    editingSnippet = CXSnippet(trigger: "", body: "", folder: folder ?? "")
                }
            case .links:
                Button("Add link", systemImage: "plus") { editingLink = CXLink(title: "", url: "https://") }
            case .clips:
                EmptyView()
            }
        }
    }

    private func reload() {
        snippets = store.snippets()
        links = store.links()
        clips = store.clips()
        pinned = CXLibraryPins(store: store).prune(keeping: clips)
    }

    private func upsert(_ snippet: CXSnippet) {
        if let index = snippets.firstIndex(where: { $0.id == snippet.id }) {
            snippets[index] = snippet
        } else {
            snippets.append(snippet)
        }
        store.saveSnippets(snippets)
    }

    private func upsert(_ link: CXLink) {
        if let index = links.firstIndex(where: { $0.id == link.id }) {
            if links[index].url != link.url { CXSiteIcon.remove(links[index]) }
            links[index] = link
        } else {
            links.append(link)
        }
        store.saveLinks(links)
    }

    private func deleteSnippet(_ id: UUID) {
        snippets.removeAll { $0.id == id }
        store.saveSnippets(snippets)
    }

    private func deleteLink(_ id: UUID) {
        if let link = links.first(where: { $0.id == id }) { CXSiteIcon.remove(link) }
        links.removeAll { $0.id == id }
        store.saveLinks(links)
    }
}

private struct CXSnippetEditor: View {
    @State var snippet: CXSnippet
    let folders: [String]
    let used: Set<String>
    let onSave: (CXSnippet) -> Void
    @Environment(\.dismiss) private var dismiss

    private var triggerIsValid: Bool {
        !snippet.trigger.isEmpty && !used.contains(snippet.trigger) && !snippet.trigger.contains(where: \.isWhitespace)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Trigger, e.g. ;addr", text: $snippet.trigger)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                } footer: {
                    if used.contains(snippet.trigger) {
                        Text("That shortcut is already in use. Choose another.").foregroundStyle(.red)
                    } else {
                        Text("Type the trigger and a space to expand it. Use a trigger without spaces.")
                    }
                }
                Section("Text") {
                    TextField("Snippet text", text: $snippet.body, axis: .vertical)
                        .lineLimit(3...10)
                }
                Section {
                    TextField("Folder (optional)", text: $snippet.folder)
                    if !folders.isEmpty {
                        Menu("Choose a folder") {
                            ForEach(folders, id: \.self) { name in
                                Button(name) { snippet.folder = name }
                            }
                        }
                    }
                } footer: {
                    Text("Variables: \(CXLibraryVariables.help)")
                }
            }
            .navigationTitle(snippet.trigger.isEmpty ? "New snippet" : snippet.trigger)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        snippet.folder = snippet.folder.trimmingCharacters(in: .whitespaces)
                        onSave(snippet)
                        dismiss()
                    }
                    .disabled(!triggerIsValid || snippet.body.isEmpty)
                }
            }
        }
    }
}

private struct CXLinkEditor: View {
    @State var link: CXLink
    let onSave: (CXLink) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $link.title)
                TextField("URL", text: $link.url)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            .navigationTitle(link.title.isEmpty ? "New link" : link.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        link.url = link.url.trimmingCharacters(in: .whitespacesAndNewlines)
                        onSave(link)
                        dismiss()
                    }
                    .disabled(link.url.isEmpty || link.url == "https://")
                }
            }
        }
    }
}
