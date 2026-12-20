import UIKit

/// Settings › Layout (`CXLayoutPreferences`): the toolbar in the strip, haptic intensity, and
/// the Duo's split keyboard per posture with its thumb reach.
@MainActor
extension FullKeyboardView {
    /// Shows the toolbar while the strip is idle and nothing else holds it (recording, the
    /// emoji or clipboard panel, a two-thumb selection).
    func refreshToolbar() {
        let shows = cxToolbarEnabled && stripIsIdle && !stripView.isHidden && !showsRecording
            && emojiPanel == nil && clipboardPanel == nil && !selectionTookStrip
            && !cxToolbar.actions.isEmpty && cxToolbar.bounds.width > 0
        guard cxToolbar.isHidden == shows else { return }
        cxToolbar.isHidden = !shows
        // Only on a change, so the recording bar's own strip fades are left alone; at alpha 0
        // the idle strip also takes no touches under the toolbar.
        stripView.alpha = shows ? 0 : 1
    }

    func toolbarTapped(_ action: CXToolbarAction) {
        keyFeedback()
        if action == .dictate {
            // The same mic action as the Hex key, so dictation behaves exactly as it does there.
            hexKeyHeld(from: "toolbar_dictate")
        } else {
            onToolbarAction?(action.rawValue)
        }
    }

    /// Called from `syncSettings`: reads the layout preferences and rebuilds the keys only when
    /// a split mode or the thumb reach changed.
    func syncCXLayout() {
        let prefs = CXLayoutPreferences()
        cxToolbarEnabled = prefs.toolbarEnabled
        cxToolbar.setActions(prefs.visibleActions)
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
