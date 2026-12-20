import AppKit
import SwiftUI

@main
struct CXKeysMacApp: App {
    @State private var engine: CXSyncEngine
    @State private var library: MacLibrary

    init() {
        let store = MacSyncStore()
        let engine = CXSyncEngine(store: store)
        _engine = State(initialValue: engine)
        _library = State(initialValue: MacLibrary(store: store))
        engine.start(activeNotification: NSApplication.didBecomeActiveNotification)
    }

    var body: some Scene {
        WindowGroup("CXKeys") {
            LibraryView(library: library, engine: engine)
                .frame(minWidth: 760, minHeight: 480)
        }
        .commands {
            CommandGroup(after: .newItem) {
                Button("Sync Now") { engine.syncNow() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(!engine.isEnabled)
            }
        }
        Settings {
            MacSyncSettings(engine: engine)
                .frame(width: 460)
        }
    }
}

enum Collection: String, Hashable, CaseIterable, Identifiable {
    case snippets, links, commands, vocabulary, clips
    var id: String { rawValue }
    var kind: CXSyncKind { CXSyncKind(rawValue: rawValue)! }
    var icon: String {
        switch self {
        case .snippets: "text.quote"
        case .links: "link"
        case .commands: "command"
        case .vocabulary: "character.book.closed"
        case .clips: "doc.on.clipboard"
        }
    }
}

struct LibraryView: View {
    let library: MacLibrary
    @Bindable var engine: CXSyncEngine
    @State private var section: Collection? = .snippets
    @State private var selectedItem: LibraryItem.ID?

    var body: some View {
        NavigationSplitView {
            List(selection: $section) {
                ForEach(Collection.allCases) { s in
                    Label(s.kind.title, systemImage: s.icon).tag(s)
                }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
            .safeAreaInset(edge: .bottom) { SyncStatusFooter(engine: engine) }
        } content: {
            switch section {
            case .vocabulary: VocabularyList(library: library)
            case .some(let s): ItemList(library: library, section: s, clipsSyncOn: engine.clipsEnabled, selection: $selectedItem)
            case nil: ContentUnavailableView("Choose a collection", systemImage: "sidebar.left")
            }
        } detail: {
            if let section, section != .vocabulary, let selectedItem {
                ItemEditor(library: library, kind: section.kind, id: selectedItem)
                    .id(selectedItem)
            } else {
                ContentUnavailableView("Select an item", systemImage: "square.and.pencil")
            }
        }
        .onChange(of: section) { selectedItem = nil }
    }
}

struct SyncStatusFooter: View {
    let engine: CXSyncEngine
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: engine.isEnabled ? "icloud" : "icloud.slash")
            if !engine.isEnabled {
                Text("Sync off")
            } else if let last = engine.lastSync {
                Text("Synced \(last, style: .relative) ago")
            } else {
                Text("Syncing…")
            }
            Spacer()
            SettingsLink { Image(systemName: "gearshape") }
                .buttonStyle(.borderless)
                .help("Sync settings")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(10)
    }
}

/// Snippets, links, commands and clips: a list with a field editor for the selected item.
struct ItemList: View {
    let library: MacLibrary
    let section: Collection
    let clipsSyncOn: Bool
    @Binding var selection: LibraryItem.ID?
    @State private var search = ""

    private var kind: CXSyncKind { section.kind }

    private var filtered: [LibraryItem] {
        let all = library.list(kind)
        guard !search.isEmpty else { return all }
        return all.filter { item in item.fields.values.contains { $0.stringValue?.localizedCaseInsensitiveContains(search) == true } }
    }

    var body: some View {
        List(selection: $selection) {
            if kind == .clips && !clipsSyncOn {
                Text("Saved clips stay on this Mac until you turn on Sync saved clips in Settings.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(filtered) { item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(primary(item)).lineLimit(1)
                    Text(secondary(item)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .tag(item.id)
                .contextMenu {
                    if kind == .clips || kind == .snippets {
                        Button("Copy") { copy(kind == .clips ? item.string("text") : item.string("body")) }
                    }
                    Button("Delete", role: .destructive) { delete(item.id) }
                }
            }
            .onDelete { offsets in
                let ids = offsets.map { filtered[$0].id }
                ids.forEach(delete)
            }
        }
        .searchable(text: $search)
        .navigationTitle(kind.title)
        .toolbar {
            Button { selection = library.add(kind).id } label: { Label("Add", systemImage: "plus") }
        }
        .onDeleteCommand { if let selection { delete(selection) } }
    }

    private func primary(_ item: LibraryItem) -> String {
        let keys = ["trigger", "title", "name", "text"]
        let value = keys.lazy.map(item.string).first { !$0.isEmpty }
        return value ?? "Untitled"
    }

    private func secondary(_ item: LibraryItem) -> String {
        let keys = ["body", "url", "prompt", "folder"]
        return keys.lazy.map(item.string).first { !$0.isEmpty } ?? ""
    }

    private func delete(_ id: LibraryItem.ID) {
        library.setList(kind, library.list(kind).filter { $0.id != id })
        if selection == id { selection = nil }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// Edits every string field of an item; other field types are kept untouched.
struct ItemEditor: View {
    let library: MacLibrary
    let kind: CXSyncKind
    let id: LibraryItem.ID

    private static let order = ["trigger", "title", "name", "folder", "url", "body", "prompt", "text"]
    private static let multiline: Set<String> = ["body", "prompt", "text", "instructions", "template"]

    private var item: LibraryItem? { library.list(kind).first { $0.id == id } }

    private var keys: [String] {
        guard let item else { return [] }
        let strings = item.fields.filter { $0.value.stringValue != nil }.map(\.key)
        return strings.sorted { a, b in
            let ia = Self.order.firstIndex(of: a) ?? Int.max, ib = Self.order.firstIndex(of: b) ?? Int.max
            return ia == ib ? a < b : ia < ib
        }
    }

    var body: some View {
        if item != nil {
            Form {
                ForEach(keys, id: \.self) { key in
                    if Self.multiline.contains(key) {
                        Section(key.capitalized) {
                            TextEditor(text: binding(key))
                                .font(.body)
                                .frame(minHeight: 160)
                        }
                    } else {
                        TextField(key.capitalized, text: binding(key))
                    }
                }
                if kind == .clips || kind == .snippets {
                    Button("Copy to Clipboard") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(item?.string(kind == .clips ? "text" : "body") ?? "", forType: .string)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(kind.title)
        } else {
            ContentUnavailableView("Item removed", systemImage: "trash")
        }
    }

    private func binding(_ key: String) -> Binding<String> {
        Binding(
            get: { item?.string(key) ?? "" },
            set: { newValue in
                var list = library.list(kind)
                guard let i = list.firstIndex(where: { $0.id == id }) else { return }
                list[i].fields[key] = .string(newValue)
                library.setList(kind, list)
            }
        )
    }
}

struct VocabularyList: View {
    let library: MacLibrary
    @State private var newTerm = ""

    var body: some View {
        List {
            Section {
                HStack {
                    TextField("Add a word or name", text: $newTerm)
                        .onSubmit(add)
                    Button("Add", action: add).disabled(newTerm.trimmingCharacters(in: .whitespaces).count < 2)
                }
            } footer: {
                Text("\(library.vocabulary.count) of \(CXSyncKind.vocabulary.maxItems) terms. Dictation spells these your way.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(library.vocabulary, id: \.self) { term in
                Text(term).contextMenu {
                    Button("Delete", role: .destructive) { remove(term) }
                }
            }
            .onDelete { offsets in
                library.vocabulary.remove(atOffsets: offsets)
                library.save(.vocabulary)
            }
        }
        .navigationTitle("Vocabulary")
    }

    private func add() {
        library.addTerm(newTerm)
        newTerm = ""
    }

    private func remove(_ term: String) {
        library.vocabulary.removeAll { $0 == term }
        library.save(.vocabulary)
    }
}

struct MacSyncSettings: View {
    @Bindable var engine: CXSyncEngine

    var body: some View {
        Form {
            Section {
                Toggle("Sync with iCloud", isOn: $engine.isEnabled)
                Text("Snippets, links, custom commands and vocabulary match your iPhone. Turning sync on only adds items; nothing here is removed.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Sync saved clips", isOn: $engine.clipsEnabled)
                    .disabled(!engine.isEnabled)
                Text("Only clips you saved. CXKeys never reads your clipboard to sync it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if engine.isEnabled {
                Section("Status") {
                    if !engine.iCloudAvailable {
                        Label("Sign in to iCloud in System Settings to sync.", systemImage: "exclamationmark.icloud")
                    }
                    LabeledContent("Last synced") {
                        if let last = engine.lastSync { Text(last, style: .relative) } else { Text("Not yet") }
                    }
                    if let error = engine.lastError {
                        Text(error).font(.caption).foregroundStyle(.secondary)
                    }
                    Button("Sync Now") { engine.syncNow() }.disabled(engine.isSyncing)
                }
            }
        }
        .formStyle(.grouped)
        .padding(.vertical, 8)
    }
}
