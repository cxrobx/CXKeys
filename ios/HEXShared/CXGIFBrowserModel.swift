import Foundation
import Observation
import UIKit
import UniformTypeIdentifiers

@MainActor @Observable
final class CXGIFBrowserModel {
    let provider: CXGIFProvider
    let topics: [String]
    let fixture: Bool
    private let preferences: CXGIFPreferences
    private let key: String
    private(set) var kind: CXGIFKind = .gif
    private(set) var section: CXGIFSection = .explore
    private(set) var query = ""
    private(set) var items = [CXGIFItem]()
    private(set) var loading = false
    private(set) var error: String?
    private(set) var toast: String?
    private(set) var playing = true
    private(set) var hasMore = false
    private(set) var favorites = Set<String>()
    private(set) var copying: String?
    private(set) var editing = false
    private(set) var completions: [String] = []
    var draft = ""
    var availableKinds: [CXGIFKind] { provider.kinds }

    @ObservationIgnored private var page = 0
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var copyTask: Task<Void, Never>?
    @ObservationIgnored private var playbackOverride = false
    @ObservationIgnored private let insert: (String) -> Void

    init(selection: String, preferences: CXGIFPreferences, fixture: Bool = false,
         insert: @escaping (String) -> Void) {
        self.insert = insert
        self.fixture = fixture
        self.preferences = preferences
        let source: CXGIFProvider = fixture ? .giphy : preferences.effective { CXGIFCredentials.read($0) != nil }
        provider = source
        key = fixture ? "" : CXGIFCredentials.read(source) ?? ""
        let selected = selection.trimmingCharacters(in: .whitespacesAndNewlines)
        var chips = ["LOL", "WTF", "Facepalm", "Excited", "Love", "Applause", "Memes", "Yes", "No", "Oops",
                     "Party", "Wow", "Thank you", "Happy birthday", "Cat", "Dance", "Dog", "Fireworks", "Heart", "Space"]
        if (1...60).contains(selected.count), !chips.contains(selected) { chips.insert(selected, at: 0) }
        topics = chips
    }

    func start(autoplay: Bool) {
        updateAutoplay(autoplay)
        favorites = Set(preferences.ids(provider, kind, .favorites))
        if items.isEmpty && !loading { refresh() }
    }

    func stop() {
        loadTask?.cancel()
        noticeTask?.cancel()
        copyTask?.cancel()
        loading = false
        copying = nil
        toast = nil
    }

    func updateAutoplay(_ allowed: Bool) { if !playbackOverride { playing = allowed } }
    func togglePlayback() { playbackOverride = true; playing.toggle() }

    func beginSearch() {
        draft = query
        completions = []
        editing = true
    }

    func cancelSearch() { editing = false; draft = ""; completions = [] }

    func search(_ term: String) {
        cancelSearch()
        section = .explore
        query = String(term.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        refresh()
    }

    func selectKind(_ newKind: CXGIFKind) {
        guard availableKinds.contains(newKind), newKind != kind else { return }
        kind = newKind
        favorites = Set(preferences.ids(provider, kind, .favorites))
        refresh()
    }

    func selectSection(_ newSection: CXGIFSection) {
        guard section != newSection || !query.isEmpty else { return }
        section = newSection
        query = ""
        refresh()
    }

    func more() { if hasMore && !loading && error == nil { refresh(appending: true) } }
    func retry() { refresh(appending: !items.isEmpty) }

    func suggest() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let local = topics + ["Laughing", "Happy", "Sounds good", "Good morning", "Good night", "Hug", "Surprised",
                              "Congratulations", "Cat dancing", "Cat typing", "Happy dance", "Thumbs up", "Eye roll",
                              "Happy tears", "Love you", "Sad", "Mind blown", "Cheers", "Crying", "Confused"]
        completions = Array(local.filter { text.isEmpty || $0.localizedCaseInsensitiveContains(text) }.prefix(6))
        guard !fixture, provider != .commons, preferences.onlineSuggestions, text.count >= 2 else { return }
        do {
            try await Task.sleep(for: .milliseconds(450))
            let remote = try await CXGIFService.suggestions(provider: provider, query: text, key: key)
            try Task.checkCancellation()
            if editing && !remote.isEmpty { completions = remote }
        } catch { /* Keep local completions when offline or rate limited. */ }
    }

    private func refresh(appending: Bool = false) {
        loadTask?.cancel()
        let next = appending ? page + 1 : 1
        if !appending { items = []; page = 0; hasMore = false }
        loading = true
        toast = nil
        error = nil
        loadTask = Task { [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { loading = false } }
            do {
                let fresh = try await results(page: next)
                try Task.checkCancellation()
                var seen = Set(items.map(\.id))
                let unique = fresh.filter { seen.insert($0.id).inserted }
                items.append(contentsOf: unique)
                page = next
                hasMore = !fixture && section == .explore && provider != .commons &&
                    !unique.isEmpty && fresh.count >= CXGIFService.perPage && next < 25
            } catch {
                guard !Task.isCancelled else { return }
                switch error {
                case CXGIFService.Failure.rateLimited: self.error = "Search limit reached. Try again later."
                case CXGIFService.Failure.invalidKey, CXGIFService.Failure.unauthorized:
                    self.error = "Check your \(provider.title) key in CXKeys → GIF search."
                default: self.error = "Couldn’t load \(provider.title). Check your connection."
                }
            }
        }
    }

    private func results(page: Int) async throws -> [CXGIFItem] {
        let ids = preferences.ids(provider, kind, section)
        #if DEBUG
        if fixture {
            return (section == .explore ? (0..<24).map(String.init) : ids).map { id in
                let url = URL(string: "cxkeys-fixture://gif/\(id)")!
                let name = query.isEmpty ? "Sample" : query
                return CXGIFItem(id: id, provider: provider, kind: kind, title: "\(name) \(id)",
                                 preview: url, original: url, source: url, credit: "")
            }
        }
        #endif
        if section != .explore {
            guard !ids.isEmpty else { return [] }
            if provider == .commons { return try await CXGIFSearch.lookup(ids).map(\.item) }
            return try await CXGIFService.resolve(provider: provider, kind: kind, ids: ids, key: key)
        }
        if provider == .commons { return try await CXGIFSearch.search(query.isEmpty ? "dance" : query).map(\.item) }
        return try await CXGIFService.fetch(provider: provider, kind: kind, query: query, page: page, key: key)
    }

    func favorite(_ item: CXGIFItem) {
        let ids = preferences.mark(item, in: .favorites)
        favorites = Set(ids)
        if section == .favorites { items.removeAll { !favorites.contains($0.id) } }
        notify(favorites.contains(item.id) ? "Saved to Favorites" : "Removed from Favorites")
    }

    func copy(_ item: CXGIFItem) {
        guard copying == nil else { return }
        copying = item.id
        let term = query
        copyTask = Task { [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { copying = nil } }
            do {
                let data = try await CXGIFMedia.load(item.original)
                let type = try await CXGIFMedia.contentType(data, kind: item.kind)
                try Task.checkCancellation()
                if !fixture { UIPasteboard.general.setData(data, forPasteboardType: type) }
                preferences.mark(item, in: .recent)
                notify("Copied · Paste in your app")
                if !fixture && provider == .klipy {
                    Task { [key] in await CXGIFService.shared(item, key: key, query: term.isEmpty ? nil : term) }
                }
            } catch {
                if !Task.isCancelled { notify("Couldn’t copy. Try again or hold for a link.") }
            }
        }
    }

    func insertLink(_ url: URL) { insert(url.absoluteString) }

    private func notify(_ text: String) {
        noticeTask?.cancel()
        toast = text
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.7))
            if !Task.isCancelled { self?.toast = nil }
        }
    }
}
