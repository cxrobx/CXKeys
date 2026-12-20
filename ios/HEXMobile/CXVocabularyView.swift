import SwiftUI

/// Suggest spellings from repeated, deliberate edits only. Nothing enters the shared
/// vocabulary or iCloud until the user taps Add.
enum CXVocabularyReview {
    static func candidates(snapshot: TypingJournalSnapshot, saved: [String], disabled: Set<String>,
                           perLanguage: Bool, hidden: (String) -> Bool) -> [String] {
        var seen = Set(saved.map(VocabularySpelling.normalizedKey))
        let fixes = perLanguage ? snapshot.learnedDictationFixesByLanguage() : snapshot.learnedDictationFixes
        var counts: [String: Int] = [:]
        for fix in fixes where !disabled.contains(fix.id) && fix.count >= 2 {
            counts[fix.meant, default: 0] += fix.count
        }
        for edit in snapshot.corrections where edit.kind == .retyped && edit.teaches {
            counts[edit.final, default: 0] += 1
        }
        let sorted = counts.filter { $0.value >= 2 }.sorted {
            $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value
        }
        return sorted.compactMap { entry -> String? in
            let word = entry.key
            guard word.allSatisfy({ $0.isLetter || $0.isWhitespace || "-'’".contains($0) }),
                  !hidden(word), let term = CustomVocabularySettings.sanitize([word]).first,
                  seen.insert(VocabularySpelling.normalizedKey(term)).inserted else { return nil }
            return term
        }.prefix(8).map { $0 }
    }
}

struct CXVocabularyView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var terms = CustomVocabularySettings().terms
    @State private var dictation = CustomVocabularySettings().isEnabled
    @State private var draft = ""
    @State private var error: String?
    @State private var suggestions: [String] = []

    var body: some View {
        Form {
            Section {
                Toggle("Use in dictation", isOn: $dictation)
                    .onChange(of: dictation) { _, value in CustomVocabularySettings().isEnabled = value }
            } footer: {
                Text("The keyboard uses these spellings for typing and swipe suggestions. Turn on Use in dictation to apply them to transcripts too.")
            }
            Section {
                HStack {
                    TextField("Word or phrase", text: $draft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { add(draft) }
                        .onChange(of: draft) { _, _ in error = nil }
                    Button("Add") { add(draft) }
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if let error { Text(error).foregroundStyle(.red).font(.footnote) }
            } footer: {
                Text("\(terms.count) of \(CustomVocabularySettings.maxTermCount) terms. Each term can contain up to \(CustomVocabularySettings.maxTermLength) characters.")
            }
            if !suggestions.isEmpty && terms.count < CustomVocabularySettings.maxTermCount {
                Section {
                    ForEach(suggestions, id: \.self) { word in
                        HStack {
                            Text(word)
                            Spacer()
                            Button("Add") { add(word) }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Add \(word)")
                        }
                    }
                } header: {
                    Text("From repeated corrections")
                } footer: {
                    Text("Only terms you add join your vocabulary.")
                }
            }
            if !terms.isEmpty {
                Section("Saved spellings") {
                    ForEach(terms, id: \.self) { word in Text(word) }
                        .onDelete { offsets in
                            let removed = Set(offsets.map { terms[$0] })
                            let store = CustomVocabularySettings()
                            store.terms = store.terms.filter { !removed.contains($0) }
                            reload()
                        }
                }
            }
        }
        .navigationTitle("Shared vocabulary")
        .onAppear(perform: reload)
        .onChange(of: scenePhase) { _, phase in if phase == .active { reload() } }
    }

    private func add(_ word: String) {
        let store = CustomVocabularySettings()
        let original = store.terms
        let updated = CustomVocabularySettings.sanitize(original + [word])
        guard updated.count > original.count else {
            error = original.count == CustomVocabularySettings.maxTermCount
                ? "Remove a term to make room."
                : "Use a new spelling with at least two letters or digits and no more than 64 characters."
            return
        }
        store.terms = updated
        if draft == word { draft = "" }
        error = nil
        reload()
    }

    private func reload() {
        let store = CustomVocabularySettings()
        terms = store.terms
        dictation = store.isEnabled
        let learning = TypingJournalSettings()
        guard learning.isEnabled, let folder = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: KeyboardBridge.appGroup
        ) else { suggestions = []; return }
        suggestions = CXVocabularyReview.candidates(
            snapshot: TypingJournal.load(from: folder.appendingPathComponent(TypingJournal.fileName)),
            saved: terms, disabled: learning.disabledDictationFixes, perLanguage: learning.learnsPerLanguage,
            hidden: { CXHiddenSuggestions.contains($0) }
        )
    }
}
