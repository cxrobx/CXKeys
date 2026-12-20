import SwiftUI

/// The keyboard's writing pane (~240 pt). The parent supplies the dismiss chrome and the
/// selected (or whole) input text; this pane picks a command, previews the result, and hands
/// the accepted text to `apply`. With `translate`, it translates instead of rewriting.
/// Nothing here logs the text.
struct CXWritingPane: View {
    let text: String
    let translate: Bool
    let fullAccess: Bool
    let apply: (String) -> Void

    @State private var commands: [CXWritingCommand] = []
    @State private var selectedID: String?
    @State private var targetLanguage = "en"
    @State private var phase: Phase = .idle
    @State private var job: Task<Void, Never>?
    @State private var applied = 0

    private enum Phase: Equatable {
        case idle
        case working
        case result(String)
        case failed(String)
    }

    init(text: String, translate: Bool, fullAccess: Bool, apply: @escaping (String) -> Void) {
        self.text = text
        self.translate = translate
        self.fullAccess = fullAccess
        self.apply = apply
    }

    private var store: CXWritingStore { CXWritingStore() }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if translate { languageRow } else { commandRow }
            preview
            actionRow
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 200, idealHeight: 240, maxHeight: 240, alignment: .top)
        .onAppear(perform: load)
        .onDisappear { job?.cancel() }
        .sensoryFeedback(.success, trigger: applied)
    }

    // MARK: Rows

    private var commandRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(commands) { command in
                    Button { run(command) } label: {
                        Text(command.name)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(chipBackground(selected: command.id == selectedID), in: Capsule())
                            .foregroundStyle(command.id == selectedID ? Color.white : Color.primary)
                    }
                    .buttonStyle(.plain)
                    .disabled(phase == .working)
                    .accessibilityAddTraits(command.id == selectedID ? .isSelected : [])
                }
            }
        }
        .frame(height: 34)
    }

    private var languageRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "translate")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Menu {
                ForEach(Self.languages, id: \.self) { code in
                    Button(Self.name(code)) {
                        targetLanguage = code
                        store.translateTarget = code
                        runTranslate()
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text("To \(Self.name(targetLanguage))").font(.subheadline.weight(.medium))
                    Image(systemName: "chevron.up.chevron.down").font(.caption)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
            }
            .disabled(phase == .working)
            Spacer(minLength: 0)
        }
        .frame(height: 34)
    }

    private var preview: some View {
        ScrollView {
            Group {
                switch phase {
                case .idle:
                    Text(text.isEmpty ? "Select or type some text first." : text)
                        .foregroundStyle(.secondary)
                case .working:
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(translate ? "Translating…" : "Writing…").foregroundStyle(.secondary)
                    }
                case .result(let output):
                    Text(output).foregroundStyle(.primary)
                case .failed(let message):
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
        }
        .frame(maxHeight: .infinity)
        .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityPreview)
    }

    private var actionRow: some View {
        HStack(spacing: 8) {
            Button {
                if translate { runTranslate() } else if let command = commands.first(where: { $0.id == selectedID }) { run(command) }
            } label: {
                Label("Retry", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .disabled(!canRetry)

            Spacer(minLength: 0)

            Button {
                if case .result(let output) = phase {
                    apply(output)
                    applied += 1
                }
            } label: {
                Label("Apply", systemImage: "checkmark")
                    .frame(minWidth: 80)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!hasResult)
        }
        .controlSize(.regular)
    }

    // MARK: State

    private var hasResult: Bool {
        if case .result = phase { return true }
        return false
    }

    private var canRetry: Bool {
        guard phase != .working, !text.isEmpty else { return false }
        if translate { return phase != .idle }
        return selectedID != nil
    }

    private var accessibilityPreview: String {
        switch phase {
        case .idle: text.isEmpty ? "No text selected" : "Original text: \(text)"
        case .working: translate ? "Translating" : "Writing"
        case .result(let output): "Preview: \(output)"
        case .failed(let message): message
        }
    }

    private func chipBackground(selected: Bool) -> Color {
        selected ? Color.accentColor : Color(uiColor: .tertiarySystemFill)
    }

    private func load() {
        commands = store.allCommands
        targetLanguage = store.translateTarget
        if translate, !text.isEmpty { runTranslate() }
    }

    private func run(_ command: CXWritingCommand) {
        selectedID = command.id
        start {
            try await CXWritingEngine.run(
                instructions: CXWritingPrompt.instructions(for: command),
                text: text, config: CXWritingStore().provider, fullAccess: fullAccess
            )
        }
    }

    private func runTranslate() {
        let target = targetLanguage
        start {
            try await CXWritingEngine.translate(text, to: target, config: CXWritingStore().provider, fullAccess: fullAccess)
        }
    }

    private func start(_ work: @escaping @MainActor () async throws -> String) {
        job?.cancel()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            phase = .failed(CXWritingError.emptyText.message)
            return
        }
        phase = .working
        job = Task { @MainActor in
            do {
                let output = try await work()
                guard !Task.isCancelled else { return }
                phase = .result(output)
            } catch is CancellationError {
                return
            } catch let error as CXWritingError {
                guard !Task.isCancelled else { return }
                phase = .failed(error.message)
            } catch {
                guard !Task.isCancelled else { return }
                phase = .failed(CXWritingError.network.message)
            }
        }
    }

    // MARK: Languages

    static let languages = ["en", "es", "fr", "de", "it", "pt", "ja", "ko", "zh-Hans", "ar", "hi", "ru", "nl", "pl", "tr", "uk"]

    static func name(_ code: String) -> String {
        Locale.current.localizedString(forIdentifier: code) ?? code
    }
}

#Preview {
    CXWritingPane(text: "hey can u send me the file tmrw thx", translate: false, fullAccess: true) { _ in }
        .frame(height: 240)
}
