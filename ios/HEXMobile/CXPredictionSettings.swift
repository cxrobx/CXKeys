import SwiftUI

/// Uses the same settings as the keyboard and the existing privacy controls.
struct CXPredictionSettings: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var strength = CXCorrectionStrength.current
    @State private var learning = TypingJournalSettings().isEnabled
    @State private var phrases = CXPhrasePreferences().isEnabled
    @State private var hasPhraseHistory = false
    @State private var hiddenCount = 0
    @State private var confirmClear = false

    var body: some View {
        Form {
            Section {
                Picker("Autocorrect strength", selection: $strength) {
                    ForEach(CXCorrectionStrength.allCases, id: \.rawValue) { item in
                        Text(item.title).tag(item)
                    }
                }
                .accessibilityIdentifier("cx.strength")
                .onChange(of: strength) { _, value in CXCorrectionStrength.current = value }
                Text(FullKeyboardSettings().autocorrect ? strength.detail : "Autocorrect is off in Keyboard settings.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                NavigationLink {
                    CXHiddenWordsView()
                } label: {
                    LabeledContent("Hidden suggestions", value: String(hiddenCount))
                }
                .accessibilityIdentifier("cx.hidden")
            } footer: {
                Text("Hold a suggestion and tap Never suggest to hide it. Hold your own spelling to save it to your vocabulary.")
            }
            Section {
                Toggle("Learn how I type", isOn: $learning)
                    .onChange(of: learning) { _, value in TypingJournalSettings().isEnabled = value }
                Toggle("Personal phrases", isOn: $phrases)
                    .accessibilityIdentifier("cx.phrases")
                    .disabled(!learning)
                    .onChange(of: phrases) { _, value in CXPhrasePreferences().isEnabled = value }
                if hasPhraseHistory {
                    Button("Clear phrase history", role: .destructive) { confirmClear = true }
                        .confirmationDialog("Clear learned phrases on this iPhone?", isPresented: $confirmClear) {
                            Button("Clear phrase history", role: .destructive) {
                                CXPhrasePreferences().clear()
                                reload()
                            }
                        } message: {
                            Text("Your vocabulary and snippets will stay.")
                        }
                }
            } header: {
                Text("Personalization")
            } footer: {
                Text(learning
                    ? "Personal phrases uses repeated word sequences and saved vocabulary to suggest up to three words at a time. Learning stays on this iPhone. Tap a suggestion to insert it."
                    : "Learning is paused. Turn on Learn how I type to use personal phrases.")
            }
            Section {
                NavigationLink {
                    CXVocabularyView()
                } label: {
                    Label("Shared vocabulary", systemImage: "text.book.closed")
                }.accessibilityIdentifier("cx.vocabulary")
            } footer: {
                Text("Keep the same spellings for typing, swiping and dictation. Adding a term can also sync it to your Mac if iCloud sync is on.")
            }
        }
        .navigationTitle("Predictions")
        .cxSettingsTint(.predictions)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
        .onChange(of: scenePhase) { _, phase in if phase == .active { reload() } }
    }

    private func reload() {
        CXCorrectionStore.reload()
        strength = CXCorrectionStrength.current
        learning = TypingJournalSettings().isEnabled
        phrases = CXPhrasePreferences().isEnabled
        hasPhraseHistory = CXPhrasePreferences().hasHistory
        hiddenCount = CXHiddenSuggestions.words.count
    }
}

private struct CXHiddenWordsView: View {
    @State private var words = CXHiddenSuggestions.words
    @State private var search = ""
    @State private var confirmRestore = false

    var body: some View {
        List {
            if words.isEmpty {
                ContentUnavailableView("No hidden suggestions", systemImage: "eye",
                    description: Text("Hold a predicted word on the keyboard and tap Never suggest."))
            } else {
                Section {
                    ForEach(words.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }, id: \.self) { word in
                        HStack {
                            Text(word)
                            Spacer()
                            Button("Restore") {
                                CXHiddenSuggestions.restore(word)
                                words = CXHiddenSuggestions.words
                            }
                            .accessibilityLabel("Restore \(word)")
                            .buttonStyle(.borderless)
                        }
                    }
                }
                Button("Restore all suggestions") { confirmRestore = true }
                    .confirmationDialog("Restore every hidden suggestion?", isPresented: $confirmRestore) {
                        Button("Restore all") {
                            CXHiddenSuggestions.restoreAll()
                            words = CXHiddenSuggestions.words
                        }
                    }
            }
        }
        .navigationTitle("Hidden suggestions")
        .searchable(text: $search)
        .autocorrectionDisabled()
        .onAppear { words = CXHiddenSuggestions.words }
    }
}
