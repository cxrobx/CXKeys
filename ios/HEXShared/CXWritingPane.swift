import SwiftUI

/// The keyboard's writing pane (~240 pt). The parent supplies the dismiss chrome and the
/// selected text; this pane picks a command, previews the result, and hands
/// the accepted text to `apply`. With `translate`, it translates instead of rewriting.
/// "Proofread" runs `CXProofreader` on the device, with no model or endpoint: it lists each
/// proposed fix with its reason, the user can skip any, and nothing changes until Apply.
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
    /// Proofread fixes the user turned off (by issue id).
    @State private var skipped: Set<Int> = []

    private enum Phase: Equatable {
        case idle
        case working
        case result(String)
        case proofread(CXProofreadResult)
        case failed(String)
    }

    static let proofreadID = "offline.proofread"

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
                proofreadChip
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

    private var proofreadChip: some View {
        let selected = selectedID == Self.proofreadID
        return Button(action: runProofread) {
            HStack(spacing: 5) {
                Image(systemName: "text.badge.checkmark").accessibilityHidden(true)
                Text("Proofread").font(.subheadline.weight(.medium))
                Text("Offline").font(.caption2.weight(.semibold))
                    .foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
            }
            .lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(chipBackground(selected: selected), in: Capsule())
            .foregroundStyle(selected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
        .disabled(phase == .working)
        .accessibilityLabel("Proofread offline")
        .accessibilityHint("Checks spelling slips, grammar and punctuation on this iPhone. Nothing is sent anywhere.")
        .accessibilityAddTraits(selected ? .isSelected : [])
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
                case .proofread(let result):
                    proofreadList(result)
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
        .modifier(CombinedAccessibility(enabled: !isProofread, label: accessibilityPreview))
    }

    @ViewBuilder
    private func proofreadList(_ result: CXProofreadResult) -> some View {
        if result.isClean {
            Label("No issues found. Checked on this iPhone, offline.", systemImage: "checkmark.seal")
                .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text(result.issues.count == 1 ? "1 suggestion, checked offline. Tap one to skip it."
                                              : "\(result.issues.count) suggestions, checked offline. Tap one to skip it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(result.issues) { issue in
                    proofreadRow(issue, in: result.original)
                }
                Divider()
                Text("Result").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(proofreadOutput(result)).foregroundStyle(.primary)
            }
        }
    }

    private func proofreadRow(_ issue: CXProofreadIssue, in original: String) -> some View {
        let on = !skipped.contains(issue.id)
        let shown = CXProofreader.context(of: issue, in: original)
        return Button {
            if on { skipped.insert(issue.id) } else { skipped.remove(issue.id) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(on ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(shown.before).strikethrough(on).foregroundStyle(.secondary)
                        Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        Text(shown.after).fontWeight(.semibold).foregroundStyle(on ? Color.primary : Color.secondary)
                    }
                    .lineLimit(2)
                    Text(issue.explanation).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("cx.proofread.issue.\(issue.id)")
        .accessibilityLabel("Change \(shown.before) to \(shown.after). \(issue.explanation)")
        .accessibilityValue(on ? "Will apply" : "Skipped")
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityHint(on ? "Double-tap to skip this change." : "Double-tap to include this change.")
    }

    private func proofreadOutput(_ result: CXProofreadResult) -> String {
        CXProofreader.apply(result.issues.filter { !skipped.contains($0.id) }, to: result.original)
    }

    private var actionRow: some View {
        HStack(spacing: 8) {
            Button {
                if translate { runTranslate() } else if selectedID == Self.proofreadID { runProofread() } else if let command = commands.first(where: { $0.id == selectedID }) { run(command) }
            } label: {
                Label("Retry", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .disabled(!canRetry)

            Spacer(minLength: 0)

            Button {
                switch phase {
                case .result(let output):
                    apply(output)
                    applied += 1
                case .proofread(let result):
                    apply(proofreadOutput(result))
                    applied += 1
                default:
                    break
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
        switch phase {
        case .result: return true
        // Nothing to apply when the text is clean or every fix is skipped.
        case .proofread(let result): return result.issues.contains { !skipped.contains($0.id) }
        default: return false
        }
    }

    private var isProofread: Bool {
        if case .proofread = phase { return true }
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
        case .proofread(let result): result.isClean ? "No issues found" : "Proofread suggestions"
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

    /// Local and synchronous: no engine, endpoint or Full Access needed.
    private func runProofread() {
        job?.cancel()
        selectedID = Self.proofreadID
        skipped = []
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            phase = .failed(CXWritingError.emptyText.message)
            return
        }
        guard text.utf16.count <= 4_000 else {
            phase = .failed("Select a shorter passage to proofread, up to 4,000 characters.")
            return
        }
        phase = .proofread(CXProofreader.check(text))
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

/// Combines the preview into one VoiceOver element, except for proofread suggestions, whose
/// rows each need to stay tappable.
private struct CombinedAccessibility: ViewModifier {
    let enabled: Bool
    let label: String

    func body(content: Content) -> some View {
        if enabled {
            content.accessibilityElement(children: .combine).accessibilityLabel(label)
        } else {
            content.accessibilityElement(children: .contain)
        }
    }
}

#Preview {
    CXWritingPane(text: "hey can u send me the file tmrw thx", translate: false, fullAccess: true) { _ in }
        .frame(height: 240)
}
