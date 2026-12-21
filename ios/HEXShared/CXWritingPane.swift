import SwiftUI

/// The keyboard's writing pane. The parent supplies the background, the tool title, the close
/// header and the selected text; this pane fills the rest (about 158–243 pt tall, 320–951 pt
/// wide). It picks a command, previews the result, and hands the accepted text to `apply`.
/// With `translate`, it translates instead of rewriting.
/// "Proofread" runs `CXProofreader` on the device, with no model or endpoint: it lists each
/// proposed fix with its reason, the user can skip any, and nothing changes until Apply.
/// Rewrites open on a word-level before/after comparison (`CXWritingDiff`), computed locally.
/// Nothing here logs the text, and nothing here adds a remote service.
struct CXWritingPane: View {
    let text: String
    let translate: Bool
    let fullAccess: Bool
    let apply: (String) -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var commands: [CXWritingCommand] = []
    @State private var selectedID: String?
    @State private var targetLanguage = "en"
    /// nil detects the source language from the text.
    @State private var sourceLanguage: String?
    @State private var detectedLanguage: String?
    /// After a swap, the previous translation becomes what's translated.
    @State private var swappedInput: String?
    @State private var swapBack: SwapState?
    @State private var swapTurns = 0.0
    @State private var phase: Phase = .idle
    @State private var job: Task<Void, Never>?
    @State private var applied = 0
    @State private var failures = 0
    /// Proofread fixes the user turned off (by issue id).
    @State private var skipped: Set<Int> = []
    @State private var resultView: ResultView = .changes
    @State private var comparison: [CXWritingDiff.Segment]?

    private enum Phase: Equatable {
        case idle
        case working
        case result(String)
        case proofread(CXProofreadResult)
        /// `offline` offers Proofread instead, for errors where no model can answer.
        case failed(String, offline: Bool)
    }

    private enum ResultView: Hashable { case changes, result }

    private struct SwapState: Equatable {
        let input: String?
        let direction: CXTranslateDirection
        let output: String
        let detected: String?
    }

    nonisolated static let proofreadID = "offline.proofread"

    init(text: String, translate: Bool, fullAccess: Bool, apply: @escaping (String) -> Void) {
        self.text = text
        self.translate = translate
        self.fullAccess = fullAccess
        self.apply = apply
    }

    private var store: CXWritingStore { CXWritingStore() }
    private var palette: CXGIFPalette { CXGIFPalette(tool: translate ? "translate" : "ai", scheme: scheme) }
    private var input: String { swappedInput ?? text }
    private var direction: CXTranslateDirection { CXTranslateDirection(source: sourceLanguage, target: targetLanguage) }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if translate { languageRow } else { commandRow }
            preview
            actionRow
        }
        .padding(.horizontal, 10)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear(perform: load)
        .onDisappear { job?.cancel() }
        .sensoryFeedback(.success, trigger: applied)
        .sensoryFeedback(.error, trigger: failures)
        .sensoryFeedback(.selection, trigger: selectedID)
        .sensoryFeedback(.impact(weight: .light), trigger: swapTurns)
    }

    private var motion: Animation? { reduceMotion ? nil : .snappy(duration: 0.28) }

    // MARK: Command row

    private var commandRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                proofreadChip
                ForEach(commands) { command in
                    chip(id: command.id, title: command.name, symbol: Self.symbol(for: command)) { run(command) }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
        }
        .mask(CXGIFEdgeFade(inset: 8))
        .padding(.horizontal, -8)
        .frame(height: 36)
    }

    private func chip(id: String, title: String, symbol: String, action: @escaping () -> Void) -> some View {
        let selected = selectedID == id
        return Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.caption.weight(.semibold)).accessibilityHidden(true)
                Text(title).font(.subheadline.weight(.semibold))
            }
            .lineLimit(1)
            .padding(.horizontal, 11)
            .frame(height: 32)
            .foregroundStyle(selected ? palette.ink : Color.primary)
            .modifier(ChipFace(palette: palette, selected: selected))
        }
        .buttonStyle(CXGIFPressStyle(scale: 0.94))
        .disabled(phase == .working)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var proofreadChip: some View {
        let selected = selectedID == Self.proofreadID
        return Button(action: runProofread) {
            HStack(spacing: 5) {
                Image(systemName: "text.badge.checkmark").font(.caption.weight(.semibold)).accessibilityHidden(true)
                Text("Proofread").font(.subheadline.weight(.semibold))
                Text("OFFLINE")
                    .font(.system(size: 9, weight: .bold))
                    .tracking(0.4)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background((selected ? palette.ink : palette.lead).opacity(0.16), in: Capsule())
                    .foregroundStyle(selected ? palette.ink : palette.lead)
            }
            .lineLimit(1)
            .padding(.horizontal, 11)
            .frame(height: 32)
            .foregroundStyle(selected ? palette.ink : Color.primary)
            .modifier(ChipFace(palette: palette, selected: selected))
        }
        .buttonStyle(CXGIFPressStyle(scale: 0.94))
        .disabled(phase == .working)
        .accessibilityLabel("Proofread offline")
        .accessibilityHint("Checks spelling slips, grammar and punctuation on this iPhone. Nothing is sent anywhere.")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    nonisolated static func symbol(for command: CXWritingCommand) -> String {
        switch command.id {
        case CXWritingBuiltin.grammar.id: "checkmark.circle"
        case CXWritingBuiltin.shorten.id: "arrow.down.right.and.arrow.up.left"
        case CXWritingBuiltin.professional.id: "briefcase"
        case CXWritingBuiltin.myStyleID: "person.crop.circle"
        case CXWritingBuiltin.codingPrompt.id: "chevron.left.forwardslash.chevron.right"
        default: "sparkles"
        }
    }

    // MARK: Language row

    private var languageRow: some View {
        HStack(spacing: 6) {
            sourceMenu
            swapButton
            targetMenu
        }
        .frame(height: 36)
    }

    private var sourceMenu: some View {
        Menu {
            Button {
                pickSource(nil)
            } label: {
                if sourceLanguage == nil { Label("Detect automatically", systemImage: "checkmark") } else { Text("Detect automatically") }
            }
            Divider()
            ForEach(Self.menuLanguages(including: sourceLanguage), id: \.self) { code in
                Button {
                    pickSource(code)
                } label: {
                    if code == sourceLanguage { Label(Self.name(code), systemImage: "checkmark") } else { Text(Self.name(code)) }
                }
            }
        } label: {
            languageFace(caption: sourceLanguage == nil ? "DETECTED" : "FROM",
                         title: sourceTitle, symbol: sourceLanguage == nil ? "sparkle.magnifyingglass" : nil)
        }
        .disabled(phase == .working)
        .accessibilityLabel("From \(sourceAccessibility)")
        .accessibilityHint("Choose the language of the text, or let CXKeys detect it.")
    }

    private var targetMenu: some View {
        Menu {
            ForEach(Self.menuLanguages(including: targetLanguage), id: \.self) { code in
                Button {
                    pickTarget(code)
                } label: {
                    if code == targetLanguage { Label(Self.name(code), systemImage: "checkmark") } else { Text(Self.name(code)) }
                }
            }
        } label: {
            languageFace(caption: "TO", title: Self.name(targetLanguage), symbol: nil)
        }
        .disabled(phase == .working)
        .accessibilityLabel("To \(Self.name(targetLanguage))")
        .accessibilityHint("Choose the language to translate into.")
    }

    private func languageFace(caption: String, title: String, symbol: String?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 3) {
                if let symbol { Image(systemName: symbol).accessibilityHidden(true) }
                Text(caption)
            }
            .font(.system(size: 9, weight: .bold))
            .tracking(0.5)
            .foregroundStyle(palette.lead)
            HStack(spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 34, maxHeight: 34, alignment: .leading)
        .cxGIFCap(palette, radius: 9)
    }

    private var swapButton: some View {
        Button(action: swap) {
            Image(systemName: "arrow.left.arrow.right")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(palette.ink)
                .rotationEffect(.degrees(reduceMotion ? 0 : swapTurns * 180))
                .frame(width: 40, height: 34)
                .background(palette.gradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .shadow(color: palette.trail.opacity(palette.isDark ? 0.4 : 0.28), radius: 4, y: 2)
                .opacity(canSwap ? 1 : 0.35)
        }
        .buttonStyle(CXGIFPressStyle())
        .disabled(!canSwap)
        .accessibilityLabel("Swap languages")
        .accessibilityHint("Translates the result back into \(Self.name(direction.swapped(detected: detectedLanguage)?.target ?? targetLanguage)).")
    }

    private var sourceTitle: String {
        if let sourceLanguage { return Self.name(sourceLanguage) }
        return detectedLanguage.map(Self.name) ?? "Any language"
    }

    private var sourceAccessibility: String {
        if let sourceLanguage { return Self.name(sourceLanguage) }
        return detectedLanguage.map { "\(Self.name($0)), detected" } ?? "detected automatically"
    }

    // MARK: Preview card

    private var preview: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.well)
            RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.hairline, lineWidth: 0.75)
            content
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .layoutPriority(1)
        .modifier(CombinedAccessibility(enabled: !isProofread && !isFailed, label: accessibilityPreview))
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .idle:
            scrolling {
                VStack(alignment: .leading, spacing: 4) {
                    Text(translate ? "ORIGINAL" : "PICK A COMMAND")
                        .font(.system(size: 9, weight: .bold)).tracking(0.5).foregroundStyle(.secondary)
                    Text(input).font(.callout).foregroundStyle(.secondary)
                }
            }
        case .working:
            CXWritingLoading(palette: palette, title: workingTitle)
                .transition(.opacity)
        case .result(let output):
            resultContent(output)
        case .proofread(let result):
            GeometryReader { space in
                scrolling { proofreadList(result, compact: space.size.height < 90) }
            }
        case .failed(let message, let offline):
            failure(message, offline: offline)
        }
    }

    private func scrolling<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    @ViewBuilder
    private func resultContent(_ output: String) -> some View {
        scrolling {
            Group {
                if resultView == .changes, let segments = comparison {
                    Text(diffText(segments))
                } else {
                    Text(output)
                }
            }
            .font(.callout)
            .foregroundStyle(.primary)
            .textSelection(.enabled)
            .id(resultView)
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 6)))
        }
        .animation(motion, value: resultView)
    }

    private func diffText(_ segments: [CXWritingDiff.Segment]) -> AttributedString {
        var out = AttributedString()
        for segment in segments {
            var piece = AttributedString(segment.text)
            switch segment.kind {
            case .same:
                break
            case .removed:
                piece.swiftUI.foregroundColor = .secondary
                piece.swiftUI.strikethroughStyle = Text.LineStyle(pattern: .solid, color: CXGIFPalette.danger.opacity(0.8))
                piece.swiftUI.backgroundColor = CXGIFPalette.danger.opacity(palette.isDark ? 0.16 : 0.10)
            case .added:
                piece.swiftUI.backgroundColor = palette.lead.opacity(palette.isDark ? 0.28 : 0.16)
                piece.inlinePresentationIntent = .stronglyEmphasized
            }
            out.append(piece)
        }
        return out
    }

    private func failure(_ message: String, offline: Bool) -> some View {
        scrolling {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(CXGIFPalette.danger)
                    .frame(width: 28, height: 28)
                    .background(CXGIFPalette.danger.opacity(0.14), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(message).font(.callout).foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if offline && !translate {
                        Button(action: runProofread) {
                            Label("Proofread on this iPhone instead", systemImage: "text.badge.checkmark")
                                .font(.footnote.weight(.semibold))
                                .padding(.horizontal, 10)
                                .frame(height: 28)
                                .cxGIFCap(palette, radius: 8)
                        }
                        .buttonStyle(CXGIFPressStyle(scale: 0.95))
                        .foregroundStyle(palette.lead)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: Proofread

    @ViewBuilder
    private func proofreadList(_ result: CXProofreadResult, compact: Bool) -> some View {
        if result.isClean {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(palette.lead).accessibilityHidden(true)
                Text("No issues found. Checked on this iPhone, offline.").font(.callout).foregroundStyle(.secondary)
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                if !compact {
                    Text(result.issues.count == 1 ? "1 SUGGESTION · TAP TO SKIP" : "\(result.issues.count) SUGGESTIONS · TAP TO SKIP")
                        .font(.system(size: 9, weight: .bold)).tracking(0.5)
                        .foregroundStyle(.secondary)
                }
                ForEach(result.issues) { issue in
                    proofreadRow(issue, in: result.original)
                }
                Text("RESULT").font(.system(size: 9, weight: .bold)).tracking(0.5).foregroundStyle(.secondary)
                    .padding(.top, 2)
                Text(proofreadOutput(result)).font(.callout).foregroundStyle(.primary)
                    .contentTransition(.opacity)
                    .animation(motion, value: skipped)
            }
        }
    }

    private func proofreadRow(_ issue: CXProofreadIssue, in original: String) -> some View {
        let on = !skipped.contains(issue.id)
        let shown = CXProofreader.context(of: issue, in: original)
        return Button {
            withAnimation(motion) {
                if on { skipped.insert(issue.id) } else { skipped.remove(issue.id) }
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(on ? palette.lead : Color.secondary)
                    .contentTransition(.symbolEffect(.replace))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(shown.before).strikethrough(on).foregroundStyle(.secondary)
                        Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        Text(shown.after).fontWeight(.semibold).foregroundStyle(on ? Color.primary : Color.secondary)
                    }
                    .font(.callout)
                    .lineLimit(2)
                    Text(issue.explanation).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .cxGIFCap(palette, radius: 9)
            .opacity(on ? 1 : 0.6)
        }
        .buttonStyle(CXGIFPressStyle(scale: 0.97))
        .accessibilityIdentifier("cx.proofread.issue.\(issue.id)")
        .accessibilityLabel("Change \(shown.before) to \(shown.after). \(issue.explanation)")
        .accessibilityValue(on ? "Will apply" : "Skipped")
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityHint(on ? "Double-tap to skip this change." : "Double-tap to include this change.")
    }

    private func proofreadOutput(_ result: CXProofreadResult) -> String {
        CXProofreader.apply(result.issues.filter { !skipped.contains($0.id) }, to: result.original)
    }

    // MARK: Actions

    private var actionRow: some View {
        HStack(spacing: 8) {
            Button(action: retry) {
                Label("Retry", systemImage: "arrow.clockwise")
                    .labelStyle(.iconOnly)
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 36, height: 34)
                    .cxGIFCap(palette, radius: 9)
                    .opacity(canRetry ? 1 : 0.4)
            }
            .buttonStyle(CXGIFPressStyle())
            .foregroundStyle(.primary)
            .disabled(!canRetry)

            middleControl
                .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: applyResult) {
                Label("Apply", systemImage: "checkmark")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(palette.ink)
                    .padding(.horizontal, 16)
                    .frame(minWidth: 92, minHeight: 34, maxHeight: 34)
                    .background(palette.gradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .shadow(color: palette.trail.opacity(hasResult ? (palette.isDark ? 0.4 : 0.28) : 0), radius: 5, y: 2)
                    .opacity(hasResult ? 1 : 0.4)
            }
            .buttonStyle(CXGIFPressStyle())
            .disabled(!hasResult)
        }
        .frame(height: 36)
    }

    @ViewBuilder
    private var middleControl: some View {
        switch phase {
        case .result where !translate:
            if let segments = comparison {
                compareToggle(changed: CXWritingDiff.changedWordCount(segments))
            }
        case .result where swappedInput != nil:
            caption("Translated back", symbol: "arrow.uturn.backward")
        case .proofread(let result) where !result.isClean:
            let kept = result.issues.count - skipped.count
            caption("\(kept) of \(result.issues.count) fixes", symbol: "checklist")
        default:
            EmptyView()
        }
    }

    private func caption(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    private func compareToggle(changed: Int) -> some View {
        HStack(spacing: 2) {
            toggleSegment("Changes", value: .changes)
            toggleSegment("Result", value: .result)
        }
        .padding(2)
        .background(palette.well, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(changed == 1 ? "1 word changed" : "\(changed) words changed")
    }

    private func toggleSegment(_ title: String, value: ResultView) -> some View {
        let on = resultView == value
        return Button {
            withAnimation(motion) { resultView = value }
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .foregroundStyle(on ? Color.primary : Color.secondary)
                .background {
                    if on { Color.clear.cxGIFCap(palette, radius: 8) }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(value == .changes ? "Show changes" : "Show result")
        .accessibilityAddTraits(on ? .isSelected : [])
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

    private var isFailed: Bool {
        if case .failed = phase { return true }
        return false
    }

    private var canRetry: Bool {
        guard phase != .working, !text.isEmpty else { return false }
        if translate { return phase != .idle }
        return selectedID != nil
    }

    private var canSwap: Bool {
        guard phase != .working, case .result = phase else { return false }
        return direction.swapped(detected: detectedLanguage) != nil
    }

    private var workingTitle: String {
        if translate { return "Translating into \(Self.name(targetLanguage))…" }
        if let name = commands.first(where: { $0.id == selectedID })?.name { return "\(name)…" }
        return "Writing…"
    }

    private var accessibilityPreview: String {
        switch phase {
        case .idle: input.isEmpty ? "No text selected" : "Original text: \(input)"
        case .working: translate ? "Translating" : "Writing"
        case .result(let output): "Preview: \(output)"
        case .proofread(let result): result.isClean ? "No issues found" : "Proofread suggestions"
        case .failed(let message, _): message
        }
    }

    // MARK: Running

    private func load() {
        commands = store.allCommands
        targetLanguage = store.translateTarget
        detectedLanguage = CXTranslateDirection.detect(text)
        if translate, !text.isEmpty { runTranslate() }
    }

    private func retry() {
        if translate { runTranslate() }
        else if selectedID == Self.proofreadID { runProofread() }
        else if let command = commands.first(where: { $0.id == selectedID }) { run(command) }
    }

    private func applyResult() {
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
    }

    private func run(_ command: CXWritingCommand) {
        selectedID = command.id
        resultView = .changes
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
            fail(CXWritingError.emptyText.message, offline: false)
            return
        }
        guard text.utf16.count <= 4_000 else {
            fail("Select a shorter passage to proofread, up to 4,000 characters.", offline: false)
            return
        }
        withAnimation(motion) { phase = .proofread(CXProofreader.check(text)) }
    }

    private func pickTarget(_ code: String) {
        targetLanguage = code
        store.translateTarget = code
        swapBack = nil
        runTranslate()
    }

    private func pickSource(_ code: String?) {
        sourceLanguage = code
        swapBack = nil
        runTranslate()
    }

    /// Translates the result back the other way. A second swap with nothing changed restores
    /// the previous translation at once, without running anything.
    private func swap() {
        guard case .result(let output) = phase, let reversed = direction.swapped(detected: detectedLanguage) else { return }
        withAnimation(motion) { swapTurns += 1 }
        let current = SwapState(input: swappedInput, direction: direction, output: output, detected: detectedLanguage)
        if let back = swapBack, back.direction.swapped(detected: back.detected) == direction {
            swappedInput = back.input
            sourceLanguage = back.direction.source
            targetLanguage = back.direction.target
            detectedLanguage = back.detected
            withAnimation(motion) { phase = .result(back.output) }
            swapBack = current
            return
        }
        swapBack = current
        swappedInput = output == text ? nil : output
        sourceLanguage = reversed.source
        targetLanguage = reversed.target
        detectedLanguage = CXTranslateDirection.detect(output)
        runTranslate()
    }

    private func runTranslate() {
        let target = targetLanguage
        let source = sourceLanguage
        let phrase = input
        start {
            try await CXWritingEngine.translate(phrase, from: source, to: target,
                                                config: CXWritingStore().provider, fullAccess: fullAccess)
        }
    }

    private func fail(_ message: String, offline: Bool) {
        withAnimation(motion) { phase = .failed(message, offline: offline) }
        failures += 1
    }

    private func start(_ work: @escaping @MainActor () async throws -> String) {
        job?.cancel()
        guard !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            fail(CXWritingError.emptyText.message, offline: false)
            return
        }
        withAnimation(motion) { phase = .working }
        job = Task { @MainActor in
            do {
                let output = try await work()
                guard !Task.isCancelled else { return }
                if !translate {
                    // Compare once per result, off the keyboard's drawing thread.
                    let source = input
                    let segments = await Task.detached(priority: .userInitiated) {
                        CXWritingDiff.segments(from: source, to: output)
                    }.value
                    guard !Task.isCancelled else { return }
                    comparison = segments
                }
                withAnimation(motion) { phase = .result(output) }
            } catch is CancellationError {
                return
            } catch let error as CXWritingError {
                guard !Task.isCancelled else { return }
                fail(error.message, offline: Self.offersProofread(error))
            } catch {
                guard !Task.isCancelled else { return }
                fail(CXWritingError.network.message, offline: true)
            }
        }
    }

    /// Errors where no model can answer right now, so the offline proofreader is the way on.
    nonisolated static func offersProofread(_ error: CXWritingError) -> Bool {
        switch error {
        case .noEngine, .needsFullAccess, .onDeviceUnavailable, .network, .timedOut, .unauthorized, .endpointRejected:
            true
        case .emptyText, .emptyResponse, .translationUnavailable:
            false
        }
    }

    // MARK: Languages

    nonisolated static let languages = ["en", "es", "fr", "de", "it", "pt", "ja", "ko", "zh-Hans", "ar", "hi", "ru", "nl", "pl", "tr", "uk"]

    /// The menu's languages, plus `code` when it's a detected or swapped language not in the list.
    nonisolated static func menuLanguages(including code: String?) -> [String] {
        guard let code, !languages.contains(code) else { return languages }
        return languages + [code]
    }

    nonisolated static func name(_ code: String) -> String {
        Locale.current.localizedString(forIdentifier: code) ?? code
    }
}

// MARK: - Pieces

/// A chip at rest is a raised key cap; selected, it fills with the tool's gradient.
private struct ChipFace: ViewModifier {
    let palette: CXGIFPalette
    let selected: Bool

    func body(content: Content) -> some View {
        if selected {
            content
                .background(palette.gradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .shadow(color: palette.trail.opacity(palette.isDark ? 0.4 : 0.25), radius: 4, y: 2)
        } else {
            content.cxGIFCap(palette, radius: 9)
        }
    }
}

/// Placeholder lines that breathe while the model works; still under Reduce Motion.
private struct CXWritingLoading: View {
    let palette: CXGIFPalette
    let title: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lit = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small).tint(palette.lead)
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
            }
            ForEach([1.0, 0.86, 0.62], id: \.self) { fraction in
                GeometryReader { proxy in
                    Capsule()
                        .fill(LinearGradient(colors: [palette.lead.opacity(0.22), palette.trail.opacity(0.22)],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: proxy.size.width * fraction)
                }
                .frame(height: 8)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .opacity(reduceMotion ? 0.85 : (lit ? 1 : 0.45))
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { lit = true }
        }
    }
}

/// Combines the preview into one VoiceOver element, except for proofread suggestions and
/// errors, whose buttons each need to stay tappable.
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
        .frame(height: 200)
}
