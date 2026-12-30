import UIKit

/// The toolbar's placement this layout, its open tray, and what the strip would have without it.
struct CXToolbarState {
    var configuredActions: [CXToolbarAction] = []
    /// The strip's own slots, middle and touch frame from the layout, in the strip's
    /// coordinates, before the toolbar takes its end.
    var baseSlots: [CGRect] = []
    var baseMidX: CGFloat?
    var baseTouch: CGRect?
    var placement: CXToolbarPlacement?
    var lift: CGFloat = 0
    /// Tools or More opened the whole row.
    var trayOpen = false
    /// The toolbar lies over the suggestions (classic, or the tray), so the strip is faded out.
    var coversStrip = false
}

private extension KeyboardLayout {
    var canToggleSplit: Bool {
        guard metrics.pad == nil, !isNumberPad else { return false }
        return isSplit || CXLayoutPreferences.splits(
            posture: posture, orientation: orientation, width: width - 2 * horizontalInset,
            folded: .split, unfolded: .split
        )
    }
}

/// Settings › Layout (`CXLayoutPreferences`): the toolbar beside the suggestions or in their
/// place, haptic intensity, and the Duo's split keyboard per posture with its thumb reach.
@MainActor
extension FullKeyboardView {
    /// Called from `layoutSubviews` once the strip has its frame: works out where the toolbar
    /// goes for this layout, never moving a key. `bar` is the bar from the keyboard's top to
    /// the strip's bottom, short of the Hex key's cell, without the lift.
    func layoutToolbar(layout: KeyboardLayout, bar: CGRect, lift: CGFloat) {
        // Re-evaluate after rotation and folding, even when settings haven't changed.
        cxToolbar.isSplitKeyboard = layout.isSplit
        let actions = cxToolbarState.configuredActions
        cxToolbar.setActions(layout.canToggleSplit ? actions : actions.filter { $0 != .splitKeyboard })
        // Clear of the top row's touch band under the strip.
        var classic = bar.intersection(layout.stripFrame)
        if classic.isNull { classic = .zero }
        classic.size.height = max(0, classic.height - KeyboardLayout.stripTouchBand)
        cxToolbarState.placement = CXToolbarPlacement.make(
            persistent: cxToolbarPersistent,
            // The unfolded Duo's wide screen is landscape to the eye, but iOS gives it the
            // upright size class, so `orientation` alone misses it.
            tucked: layout.orientation == .landscape || layout.posture == .unfoldedWide,
            actionCount: cxToolbar.actions.count,
            bar: classic,
            strip: layout.stripFrame,
            split: layout.split,
            hexOnLeading: layout.hexOnLeading,
            width: layout.width,
            horizontalInset: layout.horizontalInset
        )
        cxToolbarState.lift = lift
        refreshToolbar()
    }

    /// Shows the toolbar unless something holds the strip (recording, the emoji or clipboard
    /// panel, a two-thumb selection, a notice, a sensitive field): beside the suggestions in
    /// persistent mode, in their place only while the strip is idle in classic mode.
    func refreshToolbar() {
        guard let placement = cxToolbarState.placement else {
            cxToolbar.isHidden = true
            applyStripReserve(nil)
            return
        }
        let blocked = !cxToolbarEnabled || stripView.isHidden || showsRecording
            || emojiPanel != nil || clipboardPanel != nil || selectionTookStrip
            || cxToolbar.actions.isEmpty || placement.frame.width <= 0 || placement.frame.height <= 0
        let persistent = placement.kind != .classic
        let shows = !blocked && (persistent ? !stripBlocksTools : stripIsIdle && !stripView.showsDeletedWords)
        if !shows || !persistent { cxToolbarState.trayOpen = false }
        let tray = shows && cxToolbarState.trayOpen

        let style: CXLayoutToolbarView.Style
        let frame: CGRect
        if !persistent {
            style = .row
            frame = placement.frame
        } else if tray {
            style = .tray(closeLeading: placement.reservesLeading)
            frame = placement.trayFrame
        } else if placement.restingCount == 0 {
            style = .pinned
            frame = placement.frame
        } else {
            style = .inline(count: placement.restingCount, more: placement.overflows, moreLeading: placement.reservesLeading)
            frame = placement.frame
        }
        cxToolbar.configure(actions: cxToolbar.actions, style: style)
        cxToolbar.frame = frame.offsetBy(dx: 0, dy: cxToolbarState.lift)
        cxToolbar.isHidden = !shows
        applyStripReserve(shows && persistent ? placement : nil)

        // Only on a change, so the recording bar's own strip fades are left alone; at alpha 0
        // the strip also takes no touches under the toolbar.
        let covers = shows && (!persistent || (tray && placement.trayCoversStrip))
        guard covers != cxToolbarState.coversStrip else { return }
        cxToolbarState.coversStrip = covers
        stripView.alpha = covers ? 0 : 1
    }

    /// Labs › Delete slider crosses words out in the strip: the classic toolbar gives it back meanwhile.
    func showDeletedWords(_ words: [String]?) {
        let shown = stripView.showsDeletedWords
        stripView.showDeletedWords(words)
        if stripView.showsDeletedWords != shown { refreshToolbar() }
    }

    /// Gives the strip what the toolbar leaves of it: slots squeezed into the rest, the middle
    /// slot's centre for Undo and Paste, and the touch frame short of the tools.
    private func applyStripReserve(_ placement: CXToolbarPlacement?) {
        let state = cxToolbarState
        let reserve = placement?.stripReserve ?? 0
        let leading = placement?.reservesLeading ?? true
        let width = stripView.bounds.width
        let slots = CXToolbarPlacement.squeeze(state.baseSlots, width: width, reserve: reserve, leading: leading)
        stripView.slotFrames = slots.isEmpty ? nil : slots
        stripView.barMidX = reserve > 0 && slots.count == 3 ? slots[1].midX : state.baseMidX
        var touch = state.baseTouch
        if reserve > 0, var area = touch {
            if leading {
                let minX = max(area.minX, reserve)
                area = CGRect(x: minX, y: area.minY, width: max(0, area.maxX - minX), height: area.height)
            } else {
                area.size.width = max(0, min(area.maxX, width - reserve) - area.minX)
            }
            touch = area
        }
        stripView.barTouchFrame = touch
        stripView.contentInsets = UIEdgeInsets(top: 0, left: leading ? reserve : 0, bottom: 0, right: leading ? 0 : reserve)
    }

    /// Tools or More opens every tool over the suggestions (or along the split band); Close,
    /// a tool, typing, a new field or the keyboard going away puts it back.
    func setToolsTrayOpen(_ open: Bool) {
        guard let placement = cxToolbarState.placement, placement.kind != .classic,
              cxToolbarState.trayOpen != open else { return }
        keyFeedback()
        typingLog?.ui(open ? "tools_tray_open" : "tools_tray_close")
        cxToolbarState.trayOpen = open
        refreshToolbar()
    }

    func closeToolsTray() {
        guard cxToolbarState.trayOpen else { return }
        cxToolbarState.trayOpen = false
        refreshToolbar()
    }

    func toolbarTapped(_ action: CXToolbarAction) {
        keyFeedback()
        closeToolsTray()
        if action == .splitKeyboard {
            let layout = engine.layout
            guard layout.canToggleSplit else { return }
            let mode: CXKeyboardSplitMode = layout.isSplit ? .joined : .split
            if layout.posture == .cover {
                cxLayoutPreferences.foldedMode = mode
            } else {
                cxLayoutPreferences.unfoldedMode = mode
            }
            engine.performBatchUpdates {
                syncJoinsUnfoldedKeyboard()
                syncCXLayout()
            }
            layoutIfNeeded()
            refreshStrip()
            UIAccessibility.post(notification: .layoutChanged, argument: cxToolbar.button(of: .splitKeyboard))
        } else {
            onToolbarAction?(action.rawValue)
        }
    }

    /// Called from `syncSettings`: reads the layout preferences and rebuilds the keys only when
    /// a split mode or the thumb reach changed.
    func syncCXLayout() {
        let prefs = cxLayoutPreferences
        cxToolbarEnabled = prefs.toolbarEnabled
        cxToolbarPersistent = prefs.toolbarPersistent
        let actions = prefs.visibleActions
        if actions != cxToolbarState.configuredActions {
            cxToolbarState.configuredActions = actions
            // The placement counts the tools.
            setNeedsLayout()
        }
        hapticIntensityOverride = prefs.hapticIntensity.map { CGFloat($0) }

        let folded = prefs.foldedMode
        let unfolded = prefs.unfoldedMode
        let reach = CGFloat(prefs.thumbReach)
        if CXLayoutRuntime.foldedMode != folded || CXLayoutRuntime.unfoldedMode != unfolded || CXLayoutRuntime.thumbReach != reach {
            CXLayoutRuntime.foldedMode = folded
            CXLayoutRuntime.unfoldedMode = unfolded
            CXLayoutRuntime.thumbReach = reach
            plane.cancelAllTouches()
            dismissStyleMenu()
            engine.rebuildLayout(cause: "cx_layout")
            plane.setNeedsDisplay()
            setNeedsLayout()
        }
        refreshToolbar()
    }
}
