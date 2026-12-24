import UIKit

/// The full keyboard's toolbar (Settings › Layout › Toolbar, ordered and hidden there). How it
/// sits comes from `CXToolbarPlacement`:
///
/// - `row`: every tool in a horizontally scrolling row. Classic mode lays it over the strip
///   while the strip has nothing to show; a split Duo keyboard keeps it in the band over the
///   other half.
/// - `inline`: the first tools beside the suggestions, then More when the rest don't fit.
/// - `pinned`: one Tools button, for phone widths and every landscape keyboard.
/// - `tray`: every tool, opened from Tools or More, with Close where that button was.
@MainActor
final class CXLayoutToolbarView: UIView {
    enum Style: Equatable {
        case row
        /// `closeLeading`: Close sits at the row's leading end (where Tools or More was).
        case tray(closeLeading: Bool)
        /// The first `count` tools, then More when `more`; More leads when `moreLeading`.
        case inline(count: Int, more: Bool, moreLeading: Bool)
        case pinned
    }

    var onAction: ((CXToolbarAction) -> Void)?
    /// Tools or More: open the tray.
    var onOpenTray: (() -> Void)?
    /// Close in the tray.
    var onCloseTray: (() -> Void)?
    /// A touch here the keys should have instead (row 1's reach while you type, or a two-thumb
    /// selection), as the Hex key in the strip yields it.
    var yieldsTouch: ((CGPoint) -> Bool)?
    var ink: UIColor = .label {
        didSet {
            guard ink != oldValue else { return }
            for case let button as UIButton in stack.arrangedSubviews + [closeButton].compactMap({ $0 }) {
                button.configuration?.baseForegroundColor = ink
            }
        }
    }

    private let scroll = UIScrollView()
    private let stack = UIStackView()
    /// The tray's Close, outside the scrolling row so it never scrolls away from its end.
    private var closeButton: UIButton?
    private var scrollLeading: NSLayoutConstraint!
    private var scrollTrailing: NSLayoutConstraint!
    private var leadingPad: NSLayoutConstraint!
    private var trailingPad: NSLayoutConstraint!
    private(set) var actions: [CXToolbarAction] = []
    private(set) var style: Style = .row
    /// The tools drawn now, in order (not Tools, More or Close).
    private(set) var shownActions: [CXToolbarAction] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        accessibilityIdentifier = "cx-toolbar"
        scroll.hideEdgeEffects()
        scroll.showsHorizontalScrollIndicator = false
        scroll.alwaysBounceHorizontal = true
        scroll.delaysContentTouches = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        stack.axis = .horizontal
        stack.spacing = 4
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        leadingPad = stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 8)
        trailingPad = stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -8)
        scrollLeading = scroll.leadingAnchor.constraint(equalTo: leadingAnchor)
        scrollTrailing = scroll.trailingAnchor.constraint(equalTo: trailingAnchor)
        NSLayoutConstraint.activate([
            scrollLeading, scrollTrailing,
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            leadingPad, trailingPad,
            stack.centerYAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerYAnchor),
            stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard super.point(inside: point, with: event) else { return false }
        return yieldsTouch?(point) != true
    }

    /// Rebuilds the buttons only when the list changed, keeping the style.
    func setActions(_ new: [CXToolbarAction]) {
        configure(actions: new, style: style)
    }

    /// Rebuilds the buttons only when the list or the style changed.
    func configure(actions new: [CXToolbarAction], style newStyle: Style) {
        guard new != actions || newStyle != style || (stack.arrangedSubviews.isEmpty && !new.isEmpty) else { return }
        actions = new
        style = newStyle
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        closeButton?.removeFromSuperview()
        closeButton = nil
        scrollLeading.constant = 0
        scrollTrailing.constant = 0
        var items: [UIButton] = []
        switch newStyle {
        case .row:
            shownActions = new
            items = new.map(button(for:))
        case .tray(let closeLeading):
            shownActions = new
            items = new.map(button(for:))
            let close = control(
                symbol: "xmark", label: String(localized: "Close tools"), id: "cx-toolbar-close"
            ) { [weak self] in self?.onCloseTray?() }
            close.translatesAutoresizingMaskIntoConstraints = false
            addSubview(close)
            closeButton = close
            let width = CXToolbarPlacement.buttonWidth
            NSLayoutConstraint.activate([
                closeLeading ? close.leadingAnchor.constraint(equalTo: leadingAnchor)
                    : close.trailingAnchor.constraint(equalTo: trailingAnchor),
                close.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            if closeLeading { scrollLeading.constant = width } else { scrollTrailing.constant = -width }
        case .inline(let count, let more, let moreLeading):
            shownActions = Array(new.prefix(count))
            items = shownActions.map(button(for:))
            if more {
                let moreButton = control(
                    symbol: "ellipsis", label: String(localized: "More tools"), id: "cx-toolbar-more"
                ) { [weak self] in self?.onOpenTray?() }
                if moreLeading { items.insert(moreButton, at: 0) } else { items.append(moreButton) }
            }
        case .pinned:
            shownActions = []
            items = [control(
                symbol: "square.grid.2x2", label: String(localized: "Tools"), id: "cx-toolbar-tools"
            ) { [weak self] in self?.onOpenTray?() }]
        }
        // At rest beside the suggestions the zone is sized to its buttons, so no padding.
        let rests = switch newStyle {
        case .inline, .pinned: true
        case .row, .tray: false
        }
        stack.spacing = rests ? 0 : CXToolbarPlacement.traySpacing
        leadingPad.constant = rests ? 0 : CXToolbarPlacement.trayPadding
        trailingPad.constant = rests ? 0 : -CXToolbarPlacement.trayPadding
        scroll.alwaysBounceHorizontal = !rests
        scroll.contentOffset = .zero
        items.forEach(stack.addArrangedSubview)
    }

    /// The button drawn for `action` now, for tests and probes.
    func button(of action: CXToolbarAction) -> UIButton? {
        stack.arrangedSubviews.first { $0.accessibilityIdentifier == "cx-toolbar-\(action.rawValue)" } as? UIButton
    }

    /// Tools, More or Close, by `cx-toolbar-…` identifier, for tests and probes.
    func control(id: String) -> UIButton? {
        if closeButton?.accessibilityIdentifier == id { return closeButton }
        return stack.arrangedSubviews.first { $0.accessibilityIdentifier == id } as? UIButton
    }

    var isSplitKeyboard = false {
        didSet {
            if oldValue != isSplitKeyboard, let button = button(of: .splitKeyboard) {
                updateSplitButton(button)
            }
        }
    }

    // The icon previews the layout a tap will give you.
    private static let splitIcon = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 16)).image { _ in
        UIColor.black.set()
        for x: CGFloat in [0.75, 13.75] {
            let half = UIBezierPath(roundedRect: CGRect(x: x, y: 1.5, width: 9.5, height: 13), cornerRadius: 2)
            half.lineWidth = 1.4
            half.stroke()
            for y: CGFloat in [4, 7] {
                for offset: CGFloat in [1.75, 4, 6.25] {
                    UIBezierPath(roundedRect: CGRect(x: x + offset, y: y, width: 1.5, height: 1.5), cornerRadius: 0.4).fill()
                }
            }
            UIBezierPath(roundedRect: CGRect(x: x + 2, y: 10.5, width: 5.5, height: 1.5), cornerRadius: 0.75).fill()
        }
    }.withRenderingMode(.alwaysTemplate)

    private func updateSplitButton(_ button: UIButton) {
        button.configuration?.image = isSplitKeyboard
            ? UIImage(systemName: "keyboard", withConfiguration: UIImage.SymbolConfiguration(pointSize: 17))
            : Self.splitIcon
        button.accessibilityLabel = isSplitKeyboard ? String(localized: "Join keyboard") : CXToolbarAction.splitKeyboard.title
    }

    private func button(for action: CXToolbarAction) -> UIButton {
        let button = control(symbol: action.symbol, label: action.title, id: "cx-toolbar-\(action.rawValue)") { [weak self] in
            self?.onAction?(action)
        }
        if action == .splitKeyboard { updateSplitButton(button) }
        return button
    }

    private func control(symbol: String, label: String, id: String, action: @escaping () -> Void) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .regular))
        config.baseForegroundColor = ink
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 10)
        let button = UIButton(configuration: config, primaryAction: UIAction { _ in action() })
        button.accessibilityLabel = label
        button.accessibilityIdentifier = id
        button.widthAnchor.constraint(equalToConstant: CXToolbarPlacement.buttonWidth).isActive = true
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true
        return button
    }
}

/// Where Settings › Layout › Toolbar puts the tools for one keyboard layout, worked out from
/// the layout's strip and bar alone so the keys never move (`KeyboardLayout` is not touched):
///
/// - `classic`: the old behaviour, the whole row over the strip only while it is idle.
/// - `splitBand`: a split Duo keyboard, whose strip sits over one half, keeps every tool in
///   the empty band over the other half, under that thumb, and the strip keeps its full width.
/// - `inline`: a joined keyboard wide enough (the Duo unfolded, or turned) keeps as many tools
///   as fit at the strip's end away from the Hex key, with More for the rest, while all three
///   suggestion slots keep at least `minimumSlotWidth`.
/// - `pinned`: a phone-width strip keeps one Tools button there; it opens the whole row over
///   the strip as a tray, its close button where Tools was, so the same spot toggles it.
///
/// In landscape (the Duo's wide inner screen included) both wide kinds keep only the Tools
/// button too (`tucked`): a joined keyboard is `pinned` at any width, and a split one keeps
/// the button in the band. Its tray may use the empty middle, and lies over the suggestions
/// when every tool still wouldn't show.
///
/// Every frame is in the keyboard view's coordinates without the lift (the caller offsets it).
nonisolated struct CXToolbarPlacement: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case classic
        case splitBand
        case inline
        case pinned
    }

    var kind: Kind
    /// Where the toolbar sits at rest.
    var frame: CGRect
    /// Where the opened tray sits (pinned, or More from inline or the band): the bar's suggestion
    /// region on a joined keyboard, the band on a split one.
    var trayFrame: CGRect
    /// How much of the strip's end the toolbar takes from the suggestions (0 for classic and the
    /// band), and which end: the screen's side away from the Hex key, where More, Tools and the
    /// tray's Close sit (the band's outer end too).
    var stripReserve: CGFloat
    var reservesLeading: Bool
    /// The tools drawn at rest before More (inline and the band); every action for classic; 0
    /// when only the Tools button shows.
    var restingCount: Int
    /// Whether More shows at rest because the rest didn't fit.
    var overflows: Bool

    /// One tool button's width: Apple's 44 pt touch target.
    static let buttonWidth: CGFloat = 44
    /// The scrolling row's padding at each end, and the space between its buttons.
    static let trayPadding: CGFloat = 8
    static let traySpacing: CGFloat = 4
    /// The narrowest a suggestion slot may get beside inline tools; below it the toolbar pins.
    static let minimumSlotWidth: CGFloat = 104
    /// Fewer tools than this inline isn't worth the room; the toolbar pins instead.
    static let minimumInline = 3
    /// Space between the toolbar and the first suggestion slot.
    static let zoneGap: CGFloat = 4
    /// The split band's margin from the screen's side and from the half's inner edge.
    static let bandInset: CGFloat = 6

    /// Whether the opened tray lies over the suggestions (so the strip fades under it).
    var trayCoversStrip = false

    /// The room a tray needs to show Close and `count` tools without scrolling.
    static func trayWidth(_ count: Int) -> CGFloat {
        buttonWidth + 2 * trayPadding + CGFloat(count) * buttonWidth + CGFloat(max(0, count - 1)) * traySpacing
    }

    /// - Parameters:
    ///   - persistent: Settings › Layout › Keep tools beside suggestions; off is `classic`.
    ///   - tucked: keep the tools behind the Tools button however wide the strip is (landscape).
    ///   - bar: the classic toolbar frame, the bar's suggestion region above row 1's touch band.
    ///   - strip: `KeyboardLayout.stripFrame`, the suggestions without the Hex key's cell.
    ///   - split: the halves' inner edges when the keyboard is split.
    static func make(
        persistent: Bool,
        tucked: Bool = false,
        actionCount: Int,
        bar: CGRect,
        strip: CGRect,
        split: SplitGeometry?,
        hexOnLeading: Bool,
        width: CGFloat,
        horizontalInset: CGFloat
    ) -> CXToolbarPlacement {
        let classic = CXToolbarPlacement(
            kind: .classic, frame: bar, trayFrame: bar, stripReserve: 0, reservesLeading: false,
            restingCount: actionCount, overflows: false
        )
        guard persistent, actionCount > 0, bar.width > 0, bar.height > 0 else { return classic }

        // A split keyboard: the band over the half without the strip, clear of the middle.
        if let split {
            let minX = hexOnLeading ? split.rightEdge + bandInset : horizontalInset + bandInset
            let maxX = hexOnLeading ? width - horizontalInset - bandInset : split.leftEdge - bandInset
            let capacity = Int(((maxX - minX) / buttonWidth).rounded(.down))
            if capacity >= min(actionCount, minimumInline) {
                let (count, overflows) = tucked ? (0, true) : fit(actionCount, capacity: capacity)
                let used = CGFloat(count + (overflows ? 1 : 0)) * buttonWidth
                // Packed toward the screen's side, where that thumb holds the phone.
                let x = hexOnLeading ? maxX - used : minX
                let band = CGRect(x: x, y: bar.minY, width: used, height: bar.height)
                var tray = CGRect(x: minX, y: bar.minY, width: maxX - minX, height: bar.height)
                var covers = false
                if tucked, tray.width < trayWidth(actionCount) {
                    // Into the empty middle first, then over the suggestions, short of the Hex key.
                    let inner = hexOnLeading ? min(minX, strip.maxX + zoneGap) : max(maxX, strip.minX - zoneGap)
                    tray.size.width = hexOnLeading ? maxX - inner : inner - minX
                    if tray.width < trayWidth(actionCount) {
                        covers = true
                        tray.size.width = hexOnLeading ? maxX - bar.minX : bar.maxX - minX
                    }
                    if hexOnLeading { tray.origin.x = maxX - tray.width }
                }
                return CXToolbarPlacement(
                    kind: .splitBand, frame: band, trayFrame: tray, stripReserve: 0,
                    reservesLeading: !hexOnLeading, restingCount: count, overflows: overflows,
                    trayCoversStrip: covers
                )
            }
        }

        // A joined keyboard: the strip's end away from the Hex key (its other end holds the Hex
        // key, or on a split keyboard faces the middle).
        let leading = !hexOnLeading
        let suggestions = strip.intersection(bar)
        guard suggestions.width > buttonWidth + zoneGap else { return classic }
        let spare = suggestions.width - 3 * minimumSlotWidth - zoneGap
        let capacity = max(0, Int((spare / buttonWidth).rounded(.down)))
        let kind: Kind
        let count: Int
        let overflows: Bool
        if !tucked, capacity >= min(actionCount, minimumInline) {
            kind = .inline
            (count, overflows) = fit(actionCount, capacity: capacity)
        } else {
            kind = .pinned
            count = 0
            overflows = true
        }
        let used = CGFloat(max(1, count + (overflows && kind == .inline ? 1 : 0))) * buttonWidth
        let zone = CGRect(
            x: leading ? suggestions.minX : suggestions.maxX - used,
            y: bar.minY, width: used, height: bar.height
        )
        return CXToolbarPlacement(
            kind: kind, frame: zone, trayFrame: bar, stripReserve: used + zoneGap,
            reservesLeading: leading, restingCount: count, overflows: overflows, trayCoversStrip: true
        )
    }

    /// How many tools show before More in `capacity` buttons: all of them when they fit, else
    /// one fewer than the room so More takes the last place.
    static func fit(_ actions: Int, capacity: Int) -> (count: Int, overflows: Bool) {
        actions <= capacity ? (actions, false) : (max(0, capacity - 1), true)
    }

    /// Divide the remaining span equally. The mic and tools have already taken their
    /// space, so neither end prediction should lose any further width.
    static func squeeze(_ slots: [CGRect], width: CGFloat, reserve: CGFloat, leading: Bool) -> [CGRect] {
        guard reserve > 0, let first = slots.first, let last = slots.last else { return slots }
        let from = (first.minX, last.maxX)
        let span = from.1 - from.0
        guard span > 0 else { return slots }
        let to = leading ? (max(from.0, reserve), from.1) : (from.0, min(from.1, width - reserve))
        let cell = max(0, to.1 - to.0) / CGFloat(slots.count)
        return slots.enumerated().map { index, slot in
            CGRect(x: to.0 + CGFloat(index) * cell, y: slot.minY, width: cell, height: slot.height)
        }
    }
}
