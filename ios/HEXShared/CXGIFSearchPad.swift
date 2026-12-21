import SwiftUI

/// The pure text and layout rules behind `CXGIFSearchPad`, kept apart from the view so they can be
/// tested without rendering. Nothing here touches the host field, the text proxy or the network.
enum CXGIFSearchPadInput {
    /// The longest keyword the pad accepts.
    static let limit = 60

    enum Plane: Hashable, Sendable { case letters, numbers, symbols }
    enum Shift: Hashable, Sendable { case off, once, locked }

    enum Key: Hashable, Sendable {
        case character(String)
        case shift
        case plane(Plane)
        case delete
        case space
        case search
    }

    /// One key's place in a row. Widths are in tenths of the row; `lead`/`trail` are extra hit
    /// area (also in tenths) beside the visible keycap, so every point of the pad is tappable.
    struct Slot: Hashable, Sendable {
        let key: Key
        var width: CGFloat = 1
        var lead: CGFloat = 0
        var trail: CGFloat = 0
        var span: CGFloat { width + lead + trail }
    }

    static func inserting(_ string: String, into text: String, maximum: Int = limit) -> String {
        let room = maximum - text.count
        guard room > 0, !string.isEmpty else { return text }
        return text + string.prefix(room)
    }

    /// A space never leads and never doubles.
    static func spacing(_ text: String) -> String {
        guard let last = text.last, last != " " else { return text }
        return inserting(" ", into: text)
    }

    static func deletingBackward(_ text: String) -> String { String(text.dropLast()) }

    /// Removes trailing spaces, then the word before them: what a long-held delete does.
    static func deletingWord(_ text: String) -> String {
        var rest = Substring(text)
        while rest.last == " " { rest = rest.dropLast() }
        while let last = rest.last, last != " " { rest = rest.dropLast() }
        return String(rest)
    }

    static func clamped(_ text: String) -> String { String(text.prefix(limit)) }

    /// The keyword to search for, or nil when there's nothing to search.
    static func submission(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : clamped(trimmed)
    }

    static func rows(_ plane: Plane) -> [[Slot]] {
        func chars(_ s: String, width: CGFloat = 1) -> [Slot] {
            s.map { Slot(key: .character(String($0)), width: width) }
        }
        switch plane {
        case .letters:
            var home = chars("asdfghjkl")
            home[0].lead = 0.5
            home[home.count - 1].trail = 0.5
            return [
                chars("qwertyuiop"),
                home,
                [Slot(key: .shift, width: 1.3, trail: 0.2)] + chars("zxcvbnm")
                    + [Slot(key: .delete, width: 1.3, lead: 0.2)],
                bottomRow(.numbers),
            ]
        case .numbers:
            return [
                chars("1234567890"),
                chars("-/:;()$&@\""),
                [Slot(key: .plane(.symbols), width: 1.3, trail: 0.2)] + chars(".,?!'", width: 1.4)
                    + [Slot(key: .delete, width: 1.3, lead: 0.2)],
                bottomRow(.letters),
            ]
        case .symbols:
            return [
                chars("[]{}#%^*+="),
                chars("_\\|~<>€£¥•"),
                [Slot(key: .plane(.numbers), width: 1.3, trail: 0.2)] + chars(".,?!'", width: 1.4)
                    + [Slot(key: .delete, width: 1.3, lead: 0.2)],
                bottomRow(.letters),
            ]
        }
    }

    private static func bottomRow(_ toggle: Plane) -> [Slot] {
        [Slot(key: .plane(toggle), width: 2.5), Slot(key: .space, width: 5), Slot(key: .search, width: 2.5)]
    }

    static func identifier(_ key: Key) -> String {
        switch key {
        case let .character(c): "cx.gif.key.\(c.lowercased())"
        case .shift: "cx.gif.key.shift"
        case .plane: "cx.gif.key.mode"
        case .delete: "cx.gif.key.delete"
        case .space: "cx.gif.key.space"
        case .search: "cx.gif.key.search"
        }
    }
}

/// A self-contained keyword pad that fills the keyboard while the GIF search is open: a query
/// pill, tappable suggestions and an on-screen QWERTY with numbers and symbols. It edits only
/// `text`; it never touches the host field or becomes first responder.
struct CXGIFSearchPad: View {
    @Binding var text: String
    let placeholder: String
    let suggestions: [String]
    let submit: (String) -> Void
    let cancel: () -> Void
    let editorTitle: String?
    private var maximum: Int { editorTitle == nil ? Input.limit : 2048 }

    init(
        text: Binding<String>,
        placeholder: String,
        suggestions: [String],
        submit: @escaping (String) -> Void,
        cancel: @escaping () -> Void,
        editorTitle: String? = nil
    ) {
        _text = text
        self.placeholder = placeholder
        self.suggestions = suggestions
        self.submit = submit
        self.cancel = cancel
        self.editorTitle = editorTitle
    }

    typealias Input = CXGIFSearchPadInput

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var plane: Input.Plane = .letters
    @State private var shift: Input.Shift = .off
    @State private var lastShiftTap = Date.distantPast
    @State private var tick = 0

    private var palette: Palette { Palette(dark: colorScheme == .dark) }
    private var canSearch: Bool { Input.submission(text) != nil }

    var body: some View {
        GeometryReader { proxy in
            let m = Metrics(size: proxy.size, editor: editorTitle != nil)
            VStack(spacing: 0) {
                header(m)
                    .frame(height: m.headerHeight)
                keys(m)
                    .frame(height: m.keysHeight)
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
        }
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.55), trigger: tick)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("cx.gif.searchPad")
    }

    // MARK: Header

    @ViewBuilder
    private func header(_ m: Metrics) -> some View {
        if m.tall {
            VStack(spacing: m.headerGap) {
                HStack(spacing: 8) {
                    field(m)
                    cancelButton(m)
                }
                suggestionStrip(m)
                    .frame(height: m.suggestionHeight)
            }
            .padding(.horizontal, m.side)
            .padding(.top, m.headerTop)
            .frame(maxHeight: .infinity, alignment: .top)
        } else {
            HStack(spacing: 8) {
                if editorTitle == nil {
                    field(m).frame(width: m.compactFieldWidth)
                    suggestionStrip(m)
                } else {
                    field(m)
                }
                cancelButton(m)
            }
            .padding(.horizontal, m.side)
            .padding(.top, m.headerTop)
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private func field(_ m: Metrics) -> some View {
        HStack(spacing: 6) {
            Image(systemName: editorTitle == nil || placeholder.hasPrefix("Search") ? "magnifyingglass" : "pencil")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Palette.accent)
                .accessibilityHidden(true)
            HStack(spacing: 1) {
                if !text.isEmpty {
                    Text(text)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(palette.ink)
                        .lineLimit(1)
                        .truncationMode(.head)
                        .layoutPriority(1)
                }
                Caret(height: 19, reduceMotion: reduceMotion)
                if text.isEmpty {
                    Text(placeholder)
                        .font(.system(size: 16))
                        .foregroundStyle(palette.muted)
                        .lineLimit(1)
                        .padding(.leading, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if text.count >= maximum - 10 {
                Text("\(text.count)/\(maximum)")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(text.count >= maximum ? Palette.violet : palette.muted)
                    .accessibilityHidden(true)
            }
            if !text.isEmpty {
                Button {
                    text = ""
                    shift = .off
                    tick &+= 1
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(palette.muted)
                        .frame(width: 30, height: m.fieldHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressFade())
                .accessibilityLabel("Clear")
                .accessibilityIdentifier("cx.gif.clear")
                .transition(.opacity)
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, text.isEmpty ? 12 : 2)
        .frame(height: m.fieldHeight)
        .background(Capsule(style: .continuous).fill(palette.fieldFill))
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(Palette.accentGradient.opacity(palette.dark ? 0.75 : 0.6), lineWidth: 1.25)
        )
        .animation(.easeOut(duration: 0.15), value: text.isEmpty)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(placeholder)
        .accessibilityValue(text)
        .accessibilityAddTraits(editorTitle == nil ? .isSearchField : [])
        .accessibilityIdentifier("cx.gif.field")
    }

    private func cancelButton(_ m: Metrics) -> some View {
        Button {
            tick &+= 1
            cancel()
        } label: {
            Text("Cancel")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Palette.accentGradient)
                .padding(.horizontal, 4)
                .frame(minWidth: 44)
                .frame(height: m.fieldHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressFade())
        .accessibilityIdentifier("cx.gif.cancel")
    }

    @ViewBuilder
    private func suggestionStrip(_ m: Metrics) -> some View {
        let height = m.tall ? m.suggestionHeight : m.fieldHeight
        if suggestions.isEmpty {
            Text(m.tall ? "Type a word, then tap Search" : "")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.muted)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: m.tall ? .center : .leading)
                .accessibilityHidden(!m.tall)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(suggestions.prefix(12).enumerated()), id: \.offset) { index, word in
                        Button {
                            tick &+= 1
                            let chosen = Input.clamped(word)
                            text = chosen
                            shift = .off
                            if let query = Input.submission(chosen) { submit(query) }
                        } label: {
                            Text(word)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(palette.ink)
                                .lineLimit(1)
                                .padding(.horizontal, 12)
                                .frame(height: height - 4)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(index == 0 ? AnyShapeStyle(Palette.accentGradient.opacity(palette.dark ? 0.32 : 0.18))
                                                         : AnyShapeStyle(palette.chipFill))
                                )
                                .frame(height: height)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PressFade())
                        .accessibilityLabel(word)
                        .accessibilityHint("Searches for this")
                        .accessibilityIdentifier("cx.gif.suggestion.\(index)")
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .mask(
                LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.92),
                                       .init(color: .clear, location: 1)],
                               startPoint: .leading, endPoint: .trailing)
            )
        }
    }

    // MARK: Keys

    private func keys(_ m: Metrics) -> some View {
        let rows = Input.rows(plane)
        return VStack(spacing: 0) {
            ForEach(rows.indices, id: \.self) { r in
                HStack(spacing: 0) {
                    ForEach(rows[r], id: \.self) { slot in
                        keyView(slot, m: m)
                    }
                }
                .frame(height: m.rowHeight)
            }
        }
        .padding(.bottom, m.bottomPad)
    }

    private func keyView(_ slot: Input.Slot, m: Metrics) -> some View {
        let unit = m.width / 10
        let insets = EdgeInsets(
            top: m.vGap / 2,
            leading: m.hGap / 2 + slot.lead * unit,
            bottom: m.vGap / 2,
            trailing: m.hGap / 2 + slot.trail * unit
        )
        let key = slot.key
        return PadKey(
            size: CGSize(width: slot.span * unit, height: m.rowHeight),
            insets: insets,
            radius: m.radius,
            fill: fill(for: key),
            pressedFill: pressedFill(for: key),
            balloon: balloonText(for: key),
            balloonFill: palette.balloon,
            ink: palette.ink,
            onDown: key == .delete ? { deleteOnce(word: false) } : nil,
            onRepeat: key == .delete ? { n in deleteOnce(word: n > 18) } : nil,
            onTap: key == .delete ? nil : { press(key) },
            label: { pressed in label(for: key, pressed: pressed, m: m) }
        )
        .accessibilityElement()
        .accessibilityLabel(accessibilityLabel(for: key))
        .accessibilityValue(accessibilityValue(for: key))
        .accessibilityAddTraits(key == .search ? .isButton : .isKeyboardKey)
        .accessibilityAddTraits(key == .shift && shift != .off ? .isSelected : [])
        .accessibilityRemoveTraits(key == .search && !canSearch ? .isButton : [])
        .accessibilityAction { key == .delete ? deleteOnce(word: false) : press(key) }
        .accessibilityIdentifier(Input.identifier(key))
    }

    @ViewBuilder
    private func label(for key: Input.Key, pressed: Bool, m: Metrics) -> some View {
        switch key {
        case let .character(c):
            Text(displayed(c))
                .font(.system(size: m.letterSize, weight: .regular))
                .foregroundStyle(palette.ink)
                .offset(y: plane == .letters && shift == .off ? -1 : 0)
        case .shift:
            Image(systemName: shift == .locked ? "capslock.fill" : (shift == .once ? "shift.fill" : "shift"))
                .font(.system(size: m.symbolSize, weight: .medium))
                .foregroundStyle(shift == .off ? AnyShapeStyle(palette.ink) : AnyShapeStyle(Palette.accentGradient))
        case .delete:
            Image(systemName: pressed ? "delete.left.fill" : "delete.left")
                .font(.system(size: m.symbolSize, weight: .medium))
                .foregroundStyle(palette.ink)
        case let .plane(target):
            Text(target == .letters ? "ABC" : (target == .numbers ? "123" : "#+="))
                .font(.system(size: m.functionSize, weight: .medium))
                .foregroundStyle(palette.ink)
        case .space:
            Text("space")
                .font(.system(size: m.functionSize, weight: .regular))
                .foregroundStyle(palette.muted)
        case .search:
            HStack(spacing: 5) {
                if editorTitle == nil {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: m.functionSize - 1, weight: .bold))
                }
                Text(editorTitle ?? "Search")
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .font(.system(size: m.functionSize, weight: .semibold))
            }
            .foregroundStyle(canSearch ? Color.white : palette.ink.opacity(0.28))
        }
    }

    private func displayed(_ c: String) -> String {
        plane == .letters && shift != .off ? c.uppercased() : c
    }

    private func balloonText(for key: Input.Key) -> String? {
        if case let .character(c) = key { return displayed(c) }
        return nil
    }

    private func fill(for key: Input.Key) -> AnyShapeStyle {
        switch key {
        case .search:
            canSearch ? AnyShapeStyle(Palette.accentGradient) : AnyShapeStyle(palette.disabledFill)
        default:
            AnyShapeStyle(palette.keyFill)
        }
    }

    private func pressedFill(for key: Input.Key) -> AnyShapeStyle {
        switch key {
        case .search:
            canSearch ? AnyShapeStyle(Palette.accentPressedGradient) : AnyShapeStyle(palette.disabledFill)
        case .character:
            AnyShapeStyle(palette.keyHeld)
        case .space:
            AnyShapeStyle(palette.spaceHeld)
        default:
            AnyShapeStyle(palette.functionHeld)
        }
    }

    // MARK: Actions

    private func press(_ key: Input.Key) {
        switch key {
        case let .character(c):
            text = Input.inserting(displayed(c), into: text, maximum: maximum)
            if shift == .once { shift = .off }
        case .shift:
            let now = Date()
            if shift == .once, now.timeIntervalSince(lastShiftTap) < 0.32 {
                shift = .locked
            } else {
                shift = shift == .off ? .once : .off
            }
            lastShiftTap = now
        case let .plane(target):
            plane = target
            if target != .letters { shift = .off }
        case .delete:
            deleteOnce(word: false)
            return
        case .space:
            text = editorTitle == nil ? Input.spacing(text) : Input.inserting(" ", into: text, maximum: maximum)
            if plane != .letters { plane = .letters }
        case .search:
            guard let query = Input.submission(text) else { return }
            submit(editorTitle == nil ? query : text)
        }
        tick &+= 1
    }

    private func deleteOnce(word: Bool) {
        guard !text.isEmpty else { return }
        text = word ? Input.deletingWord(text) : Input.deletingBackward(text)
        tick &+= 1
    }

    // MARK: Accessibility

    private func accessibilityLabel(for key: Input.Key) -> String {
        switch key {
        case let .character(c): displayed(c)
        case .shift: "Shift"
        case .delete: "Delete"
        case let .plane(target):
            target == .letters ? "Letters" : (target == .numbers ? "Numbers" : "Symbols")
        case .space: "Space"
        case .search: editorTitle ?? "Search"
        }
    }

    private func accessibilityValue(for key: Input.Key) -> String {
        switch key {
        case .shift: shift == .locked ? "Caps lock" : (shift == .once ? "On" : "Off")
        case .search: canSearch ? "" : "Dimmed"
        default: ""
        }
    }
}

// MARK: - Pieces

private extension CXGIFSearchPad {
    struct Metrics {
        let width: CGFloat
        let height: CGFloat
        let tall: Bool
        let side: CGFloat
        let headerTop: CGFloat
        let headerGap: CGFloat
        let fieldHeight: CGFloat
        let suggestionHeight: CGFloat
        let headerHeight: CGFloat
        let keysHeight: CGFloat
        let bottomPad: CGFloat
        let rowHeight: CGFloat
        let hGap: CGFloat
        let vGap: CGFloat
        let radius: CGFloat
        let letterSize: CGFloat
        let symbolSize: CGFloat
        let functionSize: CGFloat
        let compactFieldWidth: CGFloat

        init(size: CGSize, editor: Bool) {
            width = max(size.width, 1)
            height = max(size.height, 1)
            tall = !editor && height >= 240
            side = min(max(width * 0.02, 6), 12)
            headerTop = tall ? 8 : 6
            headerGap = tall ? 5 : 0
            fieldHeight = tall ? 36 : 34
            suggestionHeight = tall ? 30 : 0
            headerHeight = tall ? headerTop + fieldHeight + headerGap + suggestionHeight + 2 : headerTop + fieldHeight + 3
            bottomPad = 2
            keysHeight = max(height - headerHeight, 80)
            rowHeight = (keysHeight - bottomPad) / 4
            hGap = min(max(width * 0.016, 5), 8)
            vGap = min(max(rowHeight * 0.22, 6), 10)
            let capHeight = rowHeight - vGap
            radius = capHeight >= 34 ? 8.5 : 7
            letterSize = min(max(capHeight * 0.6, 18), 24)
            symbolSize = min(max(capHeight * 0.45, 15), 19)
            functionSize = min(max(capHeight * 0.4, 14), 16.5)
            compactFieldWidth = min(max(width * 0.44, 150), 360)
        }
    }

    struct Palette {
        let dark: Bool

        static let blue = Color(red: 0x2F / 255, green: 0x7B / 255, blue: 0xFF / 255)
        static let violet = Color(red: 0x7C / 255, green: 0x5C / 255, blue: 0xFF / 255)
        static let accent = LinearGradient(colors: [blue, violet], startPoint: .topLeading, endPoint: .bottomTrailing)
        static let accentGradient = LinearGradient(colors: [blue, violet], startPoint: .leading, endPoint: .trailing)
        static let accentPressedGradient = LinearGradient(
            colors: [Color(red: 0x20 / 255, green: 0x5F / 255, blue: 0xD6 / 255),
                     Color(red: 0x5E / 255, green: 0x43 / 255, blue: 0xD9 / 255)],
            startPoint: .leading, endPoint: .trailing
        )

        private static func grey(_ v: Double) -> Color { Color(white: v / 255) }

        var ink: Color { dark ? .white : .black }
        var muted: Color { dark ? Color.white.opacity(0.56) : Color(red: 0x52 / 255, green: 0x57 / 255, blue: 0x63 / 255) }
        var keyFill: Color { dark ? Color.white.opacity(0.16) : .white }
        var keyHeld: Color { dark ? Color.white.opacity(0.32) : Self.grey(222) }
        var functionHeld: Color { dark ? Color.white.opacity(0.44) : Color(red: 197 / 255, green: 197 / 255, blue: 201 / 255) }
        var spaceHeld: Color { dark ? Color.white.opacity(0.1) : Color(red: 242 / 255, green: 242 / 255, blue: 247 / 255) }
        var disabledFill: Color { dark ? Color.white.opacity(0.1) : Color(red: 191 / 255, green: 192 / 255, blue: 197 / 255).opacity(0.6) }
        var fieldFill: Color { dark ? Color.white.opacity(0.1) : .white }
        var chipFill: Color { dark ? Color.white.opacity(0.11) : Color.black.opacity(0.065) }
        var balloon: Color { dark ? Self.grey(0x3F) : .white }
    }

    /// One key: the whole slot takes touches; the keycap sits inside it. Taps land on lift inside
    /// the slot (with a little slop), like the system keyboard; `onDown`/`onRepeat` serve delete.
    struct PadKey<Label: View>: View {
        let size: CGSize
        let insets: EdgeInsets
        let radius: CGFloat
        let fill: AnyShapeStyle
        let pressedFill: AnyShapeStyle
        let balloon: String?
        let balloonFill: Color
        let ink: Color
        let onDown: (() -> Void)?
        let onRepeat: ((Int) -> Void)?
        let onTap: (() -> Void)?
        @ViewBuilder let label: (Bool) -> Label

        @State private var pressed = false
        @State private var repeater: Task<Void, Never>?

        var body: some View {
            let capWidth = max(size.width - insets.leading - insets.trailing, 1)
            let capHeight = max(size.height - insets.top - insets.bottom, 1)
            let showBalloon = pressed && balloon != nil
            ZStack {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(pressed ? pressedFill : fill)
                    .frame(width: capWidth, height: capHeight)
                label(pressed)
                    .frame(width: capWidth, height: capHeight)
                    .opacity(showBalloon ? 0 : 1)
            }
            .overlay(alignment: .bottom) {
                if showBalloon, let balloon {
                    Text(balloon)
                        .font(.system(size: min(max(capHeight * 0.85, 26), 34), weight: .regular))
                        .foregroundStyle(ink)
                        .frame(width: capWidth + 14, height: capHeight * 1.05 + 10)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(balloonFill)
                                .shadow(color: .black.opacity(0.22), radius: 6, y: 2)
                        )
                        .offset(y: -capHeight - 4)
                        .allowsHitTesting(false)
                        .transition(.identity)
                }
            }
            .padding(insets)
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { _ in
                        guard !pressed else { return }
                        pressed = true
                        begin()
                    }
                    .onEnded { value in
                        let inside = CGRect(origin: .zero, size: size).insetBy(dx: -10, dy: -10).contains(value.location)
                        end()
                        if inside { onTap?() }
                    }
            )
            .onDisappear { end() }
            .zIndex(pressed ? 1 : 0)
        }

        private func begin() {
            guard let onDown else { return }
            onDown()
            guard let onRepeat else { return }
            repeater?.cancel()
            repeater = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(420))
                var count = 0
                while !Task.isCancelled {
                    count += 1
                    onRepeat(count)
                    try? await Task.sleep(for: .milliseconds(count > 18 ? 160 : (count > 8 ? 55 : 85)))
                }
            }
        }

        private func end() {
            pressed = false
            repeater?.cancel()
            repeater = nil
        }
    }

    /// The text caret, in the accent; it blinks unless Reduce Motion is on.
    struct Caret: View {
        let height: CGFloat
        let reduceMotion: Bool

        var body: some View {
            TimelineView(.periodic(from: .now, by: 0.55)) { context in
                let phase = Int(context.date.timeIntervalSinceReferenceDate / 0.55) % 2 == 0
                Capsule()
                    .fill(Palette.accent)
                    .frame(width: 2, height: height)
                    .opacity(reduceMotion || phase ? 1 : 0.15)
                    .animation(.easeInOut(duration: 0.18), value: phase)
            }
            .accessibilityHidden(true)
        }
    }

    /// A quick dim on press for the header's buttons.
    struct PressFade: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .opacity(configuration.isPressed ? 0.55 : 1)
                .scaleEffect(configuration.isPressed ? 0.96 : 1)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
        }
    }
}

#Preview("Tall, dark") {
    @Previewable @State var text = "happy"
    CXGIFSearchPad(text: $text, placeholder: "Search GIFs", suggestions: ["happy dance", "happy birthday", "happy cat"],
                   submit: { _ in }, cancel: {})
        .frame(height: 275)
        .background(Color(white: 0.09))
        .preferredColorScheme(.dark)
}

#Preview("Compact, light") {
    @Previewable @State var text = ""
    CXGIFSearchPad(text: $text, placeholder: "Search GIFs", suggestions: [], submit: { _ in }, cancel: {})
        .frame(height: 205)
        .background(Color(red: 0.87, green: 0.88, blue: 0.9))
}
