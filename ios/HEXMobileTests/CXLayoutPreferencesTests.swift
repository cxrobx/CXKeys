import UIKit
import XCTest
@testable import HEX

/// Settings › Layout: toolbar order and hiding, haptic intensity, and the Duo's split
/// keyboard per posture with thumb reach.
@MainActor
final class CXLayoutPreferencesTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        suiteName = "CXLayoutPreferencesTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        CXLayoutRuntime.foldedMode = .automatic
        CXLayoutRuntime.unfoldedMode = .automatic
        CXLayoutRuntime.thumbReach = 0
    }

    func testToolbarDefaultsShowEveryActionInOrder() {
        let prefs = CXLayoutPreferences(defaults: defaults)
        XCTAssertTrue(prefs.toolbarEnabled)
        XCTAssertEqual(prefs.visibleActions, CXToolbarAction.allCases)
    }

    func testOrderDropsUnknownAndDuplicateIDsAndAppendsNewActions() {
        defaults.set(["dictate", "gif", "nope", "ai", "gif"], forKey: CXLayoutPreferences.Key.toolbarOrder)
        let order = CXLayoutPreferences(defaults: defaults).toolbarOrder
        XCTAssertFalse(order.contains { $0.rawValue == "dictate" })
        XCTAssertEqual(Array(order.prefix(3)), [.splitKeyboard, .gif, .ai])
        XCTAssertEqual(Set(order), Set(CXToolbarAction.allCases))
        XCTAssertEqual(order.count, CXToolbarAction.allCases.count)
    }

    func testHiddenActionsLeaveTheToolbar() {
        let prefs = CXLayoutPreferences(defaults: defaults)
        prefs.toolbarOrder = [.translate, .ai, .clipboard, .snippets, .links, .gif]
        prefs.hiddenActions = [.ai, .gif, .splitKeyboard]
        XCTAssertEqual(prefs.visibleActions, [.translate, .clipboard, .snippets, .links])
    }

    func testToolbarIDsMatchCXToolsContract() {
        let ids = Set(CXToolbarAction.allCases.filter { $0 != .splitKeyboard }.map(\.rawValue))
        XCTAssertEqual(ids, ["ai", "clipboard", "snippets", "links", "gif", "translate"])
    }

    func testHapticIntensityClampsAndClears() {
        let prefs = CXLayoutPreferences(defaults: defaults)
        XCTAssertNil(prefs.hapticIntensity)
        prefs.hapticIntensity = 1.7
        XCTAssertEqual(prefs.hapticIntensity, 1)
        prefs.hapticIntensity = nil
        XCTAssertNil(prefs.hapticIntensity)
    }

    func testAutomaticKeepsApplesSplitRule() {
        func splits(_ posture: KeyboardPosture, _ orientation: KeyboardOrientation, _ width: CGFloat) -> Bool {
            CXLayoutPreferences.splits(posture: posture, orientation: orientation, width: width, folded: .automatic, unfolded: .automatic)
        }
        XCTAssertTrue(splits(.unfoldedWide, .portrait, 951))
        XCTAssertFalse(splits(.unfoldedTall, .portrait, 669))
        XCTAssertFalse(splits(.cover, .landscape, 678))
        XCTAssertFalse(splits(.phone, .landscape, 900))
    }

    func testFoldedAndUnfoldedModesAreSeparate() {
        XCTAssertTrue(CXLayoutPreferences.splits(posture: .cover, orientation: .landscape, width: 678, folded: .split, unfolded: .joined))
        XCTAssertFalse(CXLayoutPreferences.splits(posture: .cover, orientation: .portrait, width: 466, folded: .split, unfolded: .split))
        XCTAssertFalse(CXLayoutPreferences.splits(posture: .unfoldedWide, orientation: .portrait, width: 951, folded: .split, unfolded: .joined))
        XCTAssertTrue(CXLayoutPreferences.splits(posture: .unfoldedTall, orientation: .portrait, width: 669, folded: .joined, unfolded: .split))
    }

    func testUnfoldedJoinedMirrorsLabsJoinSwitch() {
        let prefs = CXLayoutPreferences(defaults: defaults)
        prefs.unfoldedMode = .joined
        XCTAssertTrue(FullKeyboardSettings(defaults: defaults).joinsKeyboardWhenUnfolded)
        prefs.unfoldedMode = .split
        XCTAssertFalse(FullKeyboardSettings(defaults: defaults).joinsKeyboardWhenUnfolded)
    }

    func testThumbReachMovesSplitHalvesInward() throws {
        CXLayoutRuntime.thumbReach = 0
        let edge = KeyboardLayout(width: 951, posture: .unfoldedWide)
        let edgeSplit = try XCTUnwrap(edge.split)
        CXLayoutRuntime.thumbReach = 1
        let reached = KeyboardLayout(width: 951, posture: .unfoldedWide)
        let reachedSplit = try XCTUnwrap(reached.split)
        XCTAssertGreaterThan(reachedSplit.leftEdge, edgeSplit.leftEdge)
        XCTAssertLessThan(reachedSplit.rightEdge, edgeSplit.rightEdge)
        XCTAssertGreaterThanOrEqual(reachedSplit.rightEdge - reachedSplit.leftEdge, SplitGeometry.minimumMiddle)
    }

    func testSplitModeSplitsTheTurnedCover() {
        CXLayoutRuntime.foldedMode = .split
        XCTAssertTrue(KeyboardLayout(width: 678, orientation: .landscape, posture: .cover).isSplit)
        XCTAssertFalse(KeyboardLayout(width: 466, posture: .cover).isSplit)
    }

    func testMountedToolbarAtPhoneAndDuoWidths() throws {
        for width: CGFloat in [390, 466, 669, 951] {
            let target = FixtureTextTarget(text: "")
            let model = KeyboardViewModel()
            model.hasFullAccess = false
            let view = FullKeyboardView(model: model, target: target)
            view.frame = CGRect(x: 0, y: 0, width: width, height: view.preferredHeight)
            view.syncSettings()
            view.layoutIfNeeded()
            view.refreshStrip()
            XCTAssertFalse(view.cxToolbar.isHidden, "Toolbar missing at \(width) pt")
            XCTAssertGreaterThan(view.cxToolbar.frame.height, 20)
            var action: String?
            view.onToolbarAction = { action = $0 }
            view.cxToolbar.onAction?(.snippets)
            XCTAssertEqual(action, "snippets")
            let picture = UIGraphicsImageRenderer(bounds: view.bounds).image { context in
                view.layer.render(in: context.cgContext)
            }
            let attachment = XCTAttachment(image: picture)
            attachment.name = "Toolbar at \(width) points"
            attachment.lifetime = .keepAlways
            add(attachment)
            target.isSecureTextEntry = true
            view.refreshStrip()
            XCTAssertTrue(view.cxToolbar.isHidden)
        }
    }

    // MARK: Persistent toolbar

    func testPersistentToolbarDefaultsOnAndClassicStaysAvailable() {
        let prefs = CXLayoutPreferences(defaults: defaults)
        XCTAssertTrue(prefs.toolbarPersistent)
        prefs.toolbarPersistent = false
        XCTAssertFalse(CXLayoutPreferences(defaults: defaults).toolbarPersistent)
        XCTAssertFalse(CXLayoutSettingsModel(defaults: defaults).toolbarPersistent)
        CXLayoutSettingsModel(defaults: defaults).toolbarPersistent = true
        XCTAssertTrue(prefs.toolbarPersistent)
    }

    func testPlacementPinsNarrowStripsAndInlinesWideOnes() {
        let bar = CGRect(x: 0, y: 0, width: 340, height: 40)
        let pinned = CXToolbarPlacement.make(
            persistent: true, actionCount: 7, bar: bar, strip: bar, split: nil,
            hexOnLeading: false, width: 390, horizontalInset: 0
        )
        XCTAssertEqual(pinned.kind, .pinned)
        XCTAssertEqual(pinned.frame, CGRect(x: 0, y: 0, width: 44, height: 40), "one Tools button at the end away from the Hex key")
        XCTAssertEqual(pinned.stripReserve, 44 + CXToolbarPlacement.zoneGap)
        XCTAssertEqual(pinned.trayFrame, bar)

        let wide = CGRect(x: 0, y: 0, width: 610, height: 40)
        let inline = CXToolbarPlacement.make(
            persistent: true, actionCount: 7, bar: wide, strip: wide, split: nil,
            hexOnLeading: true, width: 669, horizontalInset: 0
        )
        XCTAssertEqual(inline.kind, .inline)
        XCTAssertFalse(inline.reservesLeading, "the Hex key leads, so the tools trail")
        XCTAssertEqual(inline.frame.maxX, wide.maxX)
        XCTAssertTrue(inline.overflows)
        XCTAssertEqual(CGFloat(inline.restingCount + 1) * CXToolbarPlacement.buttonWidth, inline.frame.width)
        XCTAssertGreaterThanOrEqual((wide.width - inline.stripReserve) / 3, CXToolbarPlacement.minimumSlotWidth)

        let classic = CXToolbarPlacement.make(
            persistent: false, actionCount: 7, bar: wide, strip: wide, split: nil,
            hexOnLeading: false, width: 669, horizontalInset: 0
        )
        XCTAssertEqual(classic.kind, .classic)
        XCTAssertEqual(classic.stripReserve, 0)
        XCTAssertEqual(classic.frame, wide)
    }

    func testPlacementFitsAllOrLeavesRoomForMore() {
        XCTAssertEqual(CXToolbarPlacement.fit(7, capacity: 7).count, 7)
        XCTAssertFalse(CXToolbarPlacement.fit(7, capacity: 9).overflows)
        let tight = CXToolbarPlacement.fit(7, capacity: 5)
        XCTAssertEqual(tight.count, 4)
        XCTAssertTrue(tight.overflows)
    }

    func testSqueezeSharesRemainingSpaceEqually() {
        let slots = (0..<3).map { CGRect(x: CGFloat($0) * 100, y: 0, width: 100, height: 40) }
        let leading = CXToolbarPlacement.squeeze(slots, width: 300, reserve: 60, leading: true)
        XCTAssertEqual(leading.first?.minX, 60)
        XCTAssertEqual(leading.last?.maxX, 300)
        XCTAssertEqual(leading[1].width, 80, accuracy: 0.001)
        let trailing = CXToolbarPlacement.squeeze(slots, width: 300, reserve: 60, leading: false)
        XCTAssertEqual(trailing.first?.minX, 0)
        XCTAssertEqual(trailing.last?.maxX ?? 0, 240, accuracy: 0.001)
        XCTAssertEqual(CXToolbarPlacement.squeeze(slots, width: 300, reserve: 0, leading: true), slots)
    }

    /// A keyboard as the extension mounts it, with every tool and `text` in the field.
    private func mountedKeyboard(
        width: CGFloat,
        posture: KeyboardPosture,
        text: String = "we smil",
        hex: HexKeyPlacement = .stripTrailing,
        persistent: Bool = true,
        target: FixtureTextTarget? = nil
    ) -> FullKeyboardView {
        let target = target ?? FixtureTextTarget(text: text)
        let model = KeyboardViewModel()
        model.hasFullAccess = false
        let view = FullKeyboardView(model: model, target: target)
        view.cxLayoutPreferences = CXLayoutPreferences(defaults: defaults)
        view.engine.posture = posture
        view.hexPlacementOverride = hex
        view.frame = CGRect(x: 0, y: 0, width: width, height: view.preferredHeight)
        view.syncSettings()
        view.cxToolbarEnabled = true
        view.cxToolbarPersistent = persistent
        view.engine.configureForField()
        view.setNeedsLayout()
        view.layoutIfNeeded()
        view.refreshStrip()
        return view
    }

    private func slotFramesInKeyboard(_ view: FullKeyboardView) throws -> [CGRect] {
        let slots = try XCTUnwrap(view.stripView.slotFrames)
        return slots.map { view.stripView.convert($0, to: view) }
    }

    private func center(of id: String, in view: FullKeyboardView) throws -> CGPoint {
        let button = try XCTUnwrap(view.cxToolbar.control(id: id), "no \(id)")
        view.cxToolbar.layoutIfNeeded()
        let frame = button.convert(button.bounds, to: view)
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    private func attachPicture(of view: FullKeyboardView, named name: String) {
        let picture = UIGraphicsImageRenderer(bounds: view.bounds).image { context in
            view.layer.render(in: context.cgContext)
        }
        let attachment = XCTAttachment(image: picture)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testPersistentToolsSitBesideNonemptySuggestionsAtPhoneAndDuoWidths() throws {
        let cases: [(CGFloat, KeyboardPosture, CXToolbarPlacement.Kind)] = [
            (390, .phone, .pinned), (466, .cover, .pinned), (669, .unfoldedTall, .inline), (951, .unfoldedWide, .splitBand),
        ]
        for (width, posture, kind) in cases {
            let view = mountedKeyboard(width: width, posture: posture)
            let label = "\(width) pt \(posture)"
            XCTAssertFalse(view.engine.suggestions.isEmpty, "predictions at \(label)")
            XCTAssertEqual(view.cxToolbarState.placement?.kind, kind, label)
            XCTAssertFalse(view.cxToolbar.isHidden, "tools beside the suggestions at \(label)")
            XCTAssertEqual(view.stripView.alpha, 1, "the suggestions stay visible at \(label)")
            let toolbar = view.cxToolbar.frame
            XCTAssertGreaterThanOrEqual(toolbar.width, CXToolbarPlacement.buttonWidth, label)
            XCTAssertFalse(toolbar.intersects(view.hexKey.frame), "clear of the Hex key at \(label)")
            let slots = try slotFramesInKeyboard(view)
            XCTAssertEqual(slots.count, 3)
            for (index, slot) in slots.enumerated() {
                XCTAssertFalse(slot.intersects(toolbar), "slot \(index) clear of the tools at \(label)")
                XCTAssertGreaterThan(slot.width, 80, "slot \(index) still a real target at \(label)")
                let hit = view.hitTest(CGPoint(x: slot.midX, y: slot.midY), with: nil)
                XCTAssertTrue(hit?.isDescendant(of: view.stripView) == true, "slot \(index) takes its tap at \(label)")
            }
            if kind == .inline {
                let tool = try XCTUnwrap(view.cxToolbar.shownActions.first)
                let hit = view.hitTest(try center(of: "cx-toolbar-\(tool.rawValue)", in: view), with: nil)
                XCTAssertTrue(hit?.isDescendant(of: view.cxToolbar) == true, "an inline tool takes its tap at \(label)")
            } else if kind == .pinned {
                let hit = view.hitTest(try center(of: "cx-toolbar-tools", in: view), with: nil)
                XCTAssertTrue(hit?.isDescendant(of: view.cxToolbar) == true, "Tools takes its tap at \(label)")
            }
            attachPicture(of: view, named: "Persistent tools at \(label)")
        }
    }

    func testPersistentToolsNeverMoveAKey() {
        for (width, posture) in [(390, KeyboardPosture.phone), (466, .cover), (669, .unfoldedTall), (951, .unfoldedWide)] as [(CGFloat, KeyboardPosture)] {
            let persistent = mountedKeyboard(width: width, posture: posture)
            let classic = mountedKeyboard(width: width, posture: posture, persistent: false)
            XCTAssertEqual(persistent.engine.layout.keys.map(\.frame), classic.engine.layout.keys.map(\.frame), "\(width) pt")
            XCTAssertEqual(persistent.engine.layout.keys.map(\.hitFrame), classic.engine.layout.keys.map(\.hitFrame), "\(width) pt")
            XCTAssertEqual(persistent.hexKey.frame, classic.hexKey.frame, "\(width) pt")
            XCTAssertEqual(persistent.stripView.frame, classic.stripView.frame, "\(width) pt")
        }
    }

    func testPinnedToolsOpenTheTrayRunAToolAndClose() throws {
        let view = mountedKeyboard(width: 390, posture: .phone)
        var actions: [String] = []
        view.onToolbarAction = { actions.append($0) }
        let pinned = view.cxToolbar.frame
        view.cxToolbar.control(id: "cx-toolbar-tools")?.sendActions(for: .primaryActionTriggered)
        XCTAssertTrue(view.cxToolbarState.trayOpen)
        XCTAssertEqual(view.cxToolbar.shownActions, CXToolbarAction.allCases.filter { $0 != .splitKeyboard }, "every available tool in the tray")
        XCTAssertGreaterThan(view.cxToolbar.frame.width, pinned.width * 4)
        XCTAssertEqual(view.stripView.alpha, 0, "the tray lies over the suggestions")
        let close = try center(of: "cx-toolbar-close", in: view)
        XCTAssertTrue(pinned.contains(close), "Close sits where Tools was, so the same spot toggles")
        attachPicture(of: view, named: "Tools tray at 390 points")

        view.cxToolbar.button(of: .snippets)?.sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(actions, ["snippets"])
        XCTAssertFalse(view.cxToolbarState.trayOpen, "a tool puts the tray away")
        XCTAssertEqual(view.cxToolbar.frame, pinned)
        XCTAssertEqual(view.stripView.alpha, 1)

        view.cxToolbar.control(id: "cx-toolbar-tools")?.sendActions(for: .primaryActionTriggered)
        view.cxToolbar.control(id: "cx-toolbar-close")?.sendActions(for: .primaryActionTriggered)
        XCTAssertFalse(view.cxToolbarState.trayOpen, "Close puts it away")
    }

    func testTrayCloseStaysOnScreenWithTheHexKeyLeading() throws {
        let view = mountedKeyboard(width: 390, posture: .phone, hex: .stripLeading)
        let pinned = view.cxToolbar.frame
        XCTAssertFalse(view.cxToolbarState.placement?.reservesLeading ?? true, "Tools trails, away from the Hex key")
        XCTAssertFalse(pinned.intersects(view.hexKey.frame))
        view.cxToolbar.control(id: "cx-toolbar-tools")?.sendActions(for: .primaryActionTriggered)
        view.cxToolbar.layoutIfNeeded()
        let close = try center(of: "cx-toolbar-close", in: view)
        XCTAssertTrue(pinned.contains(close), "Close where Tools was, never scrolled off")
        XCTAssertTrue(view.hitTest(close, with: nil)?.isDescendant(of: view.cxToolbar) == true)
    }

    func testTypingPutsTheTrayAwayAndRowOneKeepsItsReach() throws {
        let target = FixtureTextTarget(text: "we smil")
        let view = mountedKeyboard(width: 390, posture: .phone, target: target)
        var clock: TimeInterval = 50
        view.engine.clock = { clock }
        view.cxToolbar.control(id: "cx-toolbar-tools")?.sendActions(for: .primaryActionTriggered)
        XCTAssertTrue(view.cxToolbarState.trayOpen)
        let layout = view.engine.layout
        let e = try XCTUnwrap(layout.key(.character("e")))
        let sample = TypingLogTouchSample(point: CGPoint(x: e.frame.midX, y: e.frame.midY), timestamp: 0)
        view.plane.began(id: 1, sample: sample)
        view.plane.ended(id: 1, sample: sample)
        clock += 0.05
        XCTAssertEqual(target.text, "we smile")
        XCTAssertFalse(view.cxToolbarState.trayOpen, "typing puts the tray away")
        XCTAssertFalse(view.cxToolbar.isHidden, "Tools stays while you type")

        // Just above row 1 under the Tools button, mid-typing: the key's, not the toolbar's.
        let toolbar = view.cxToolbar.frame
        let rim = CGPoint(x: toolbar.midX, y: layout.stripFrame.maxY - 6)
        XCTAssertTrue(toolbar.contains(rim))
        XCTAssertTrue(view.hitTest(rim, with: nil) === view.plane, "row 1 keeps its reach under the tools")
        clock += 5
        let top = CGPoint(x: toolbar.midX, y: toolbar.midY)
        XCTAssertTrue(view.hitTest(top, with: nil)?.isDescendant(of: view.cxToolbar) == true, "and the tools theirs once typing stops")
    }

    func testSplitFitsInsetLandscapeWindowsWithoutOverlappingTargets() throws {
        CXLayoutRuntime.foldedMode = .split
        CXLayoutRuntime.unfoldedMode = .split
        for (width, inset, posture) in [(528, 75, KeyboardPosture.cover), (655, 7, .unfoldedTall)] {
            for layer in [KeyboardLayer.letters, .numbers, .symbols] {
                let layout = KeyboardLayout(width: CGFloat(width), orientation: .landscape, layer: layer,
                    showsGlobe: true, showsEmoji: true, posture: posture, windowInset: CGFloat(inset), numberRow: true)
                let split = try XCTUnwrap(layout.split)
                XCTAssertEqual(layout.swipePitch, layout.characterWidth + split.scaledGap, accuracy: 0.01)
                for key in layout.keys where key.row >= 0 {
                    XCTAssertGreaterThanOrEqual(key.frame.minX, 0)
                    XCTAssertLessThanOrEqual(key.frame.maxX, layout.width)
                    XCTAssertGreaterThan(key.hitFrame.width, 0)
                    for other in layout.keys where other.row == key.row && key.frame.midX < other.frame.midX {
                        XCTAssertLessThanOrEqual(key.hitFrame.maxX, other.hitFrame.minX + 0.01)
                    }
                }
            }
        }
    }

    func testSwitchLayoutFromKeyboardAndRememberEachScreen() throws {
        let prefs = CXLayoutPreferences(defaults: defaults)
        let target = FixtureTextTarget(text: "we smil")
        let view = mountedKeyboard(width: 655, posture: .unfoldedTall, target: target)
        view.orientationOverride = .landscape
        view.layoutIfNeeded()

        func toggle(_ view: FullKeyboardView, toSplit split: Bool) throws {
            XCTAssertEqual(view.engine.layout.isSplit, !split)
            // Turned, the switch waits behind Tools.
            if view.cxToolbar.style == .pinned { view.setToolsTrayOpen(true) }
            let button = try XCTUnwrap(view.cxToolbar.button(of: .splitKeyboard))
            XCTAssertEqual(button.accessibilityLabel, split ? "Split keyboard" : "Join keyboard")
            let point = try center(of: "cx-toolbar-splitKeyboard", in: view)
            XCTAssertTrue(view.hitTest(point, with: nil) === button)
            button.sendActions(for: .primaryActionTriggered)
            view.layoutIfNeeded()
            XCTAssertEqual(view.engine.layout.isSplit, split)
            XCTAssertFalse(view.cxToolbarState.trayOpen)
        }

        attachPicture(of: view, named: "Joined landscape")
        try toggle(view, toSplit: true)
        attachPicture(of: view, named: "Split landscape")
        XCTAssertEqual(prefs.unfoldedMode, .split)
        XCTAssertEqual(prefs.foldedMode, .automatic)
        try toggle(view, toSplit: false)
        XCTAssertTrue(prefs.joinsUnfoldedKeyboard)
        XCTAssertEqual(target.text, "we smil")

        let cover = mountedKeyboard(width: 528, posture: .cover)
        cover.orientationOverride = .landscape
        cover.layoutIfNeeded()
        try toggle(cover, toSplit: true)
        attachPicture(of: cover, named: "Split cover landscape")
        XCTAssertEqual(prefs.foldedMode, .split)
        XCTAssertEqual(prefs.unfoldedMode, .joined)
        let inner = mountedKeyboard(width: 951, posture: .unfoldedWide)
        try toggle(inner, toSplit: true)
        XCTAssertFalse(prefs.joinsUnfoldedKeyboard)
        try toggle(inner, toSplit: false)
        XCTAssertEqual(prefs.foldedMode, .split)
    }

    func testSwitchAppearsOnlyWhenTwoHalvesFitAndRespectsVisibility() {
        let view = mountedKeyboard(width: 466, posture: .cover)
        XCTAssertFalse(view.cxToolbar.actions.contains(.splitKeyboard))
        view.frame.size.width = 678
        view.layoutIfNeeded()
        XCTAssertTrue(view.cxToolbar.actions.contains(.splitKeyboard))
        view.frame.size.width = 466
        view.layoutIfNeeded()
        XCTAssertFalse(view.cxToolbar.actions.contains(.splitKeyboard))
        XCTAssertFalse(mountedKeyboard(width: 800, posture: .phone).cxToolbar.actions.contains(.splitKeyboard))
        view.cxLayoutPreferences.hiddenActions = [.splitKeyboard]
        view.frame.size.width = 678
        view.syncSettings()
        view.layoutIfNeeded()
        XCTAssertFalse(view.cxToolbar.actions.contains(.splitKeyboard))
    }

    func testInlineToolsAtDuoInnerWidthOfferMoreForTheRest() throws {
        let view = mountedKeyboard(width: 669, posture: .unfoldedTall)
        let placement = try XCTUnwrap(view.cxToolbarState.placement)
        XCTAssertEqual(placement.kind, .inline)
        XCTAssertEqual(view.cxToolbar.shownActions, Array(CXToolbarAction.allCases.prefix(placement.restingCount)), "the first tools in order")
        if placement.overflows {
            XCTAssertNotNil(view.cxToolbar.control(id: "cx-toolbar-more"))
            view.cxToolbar.control(id: "cx-toolbar-more")?.sendActions(for: .primaryActionTriggered)
            XCTAssertTrue(view.cxToolbarState.trayOpen)
            XCTAssertEqual(view.cxToolbar.shownActions, CXToolbarAction.allCases)
        } else {
            XCTAssertEqual(view.cxToolbar.shownActions, CXToolbarAction.allCases)
        }
        var action: String?
        view.onToolbarAction = { action = $0 }
        view.cxToolbar.button(of: .ai)?.sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(action, "ai")
        XCTAssertFalse(view.cxToolbarState.trayOpen)
    }

    func testSplitDuoKeepsToolsOverTheOtherHalfAndTheStripWhole() throws {
        for hex in [HexKeyPlacement.stripTrailing, .stripLeading] {
            let view = mountedKeyboard(width: 951, posture: .unfoldedWide, hex: hex)
            let layout = view.engine.layout
            let split = try XCTUnwrap(layout.split)
            let placement = try XCTUnwrap(view.cxToolbarState.placement)
            XCTAssertEqual(placement.kind, .splitBand, "\(hex)")
            XCTAssertEqual(placement.stripReserve, 0)
            XCTAssertEqual(view.stripView.contentInsets, .zero)
            let expected = layout.stripSlotFrames.map { $0.offsetBy(dx: -layout.stripFrame.minX, dy: -layout.stripFrame.minY) }
            XCTAssertEqual(view.stripView.slotFrames, expected, "the suggestions keep every point")
            let band = view.cxToolbar.frame
            if layout.hexOnLeading {
                XCTAssertGreaterThanOrEqual(band.minX, split.rightEdge, "over the right half")
            } else {
                XCTAssertLessThanOrEqual(band.maxX, split.leftEdge, "over the left half")
            }
            XCTAssertFalse(band.intersects(view.stripView.frame))
            XCTAssertEqual(view.cxToolbar.shownActions.count, placement.restingCount)
            attachPicture(of: view, named: "Split band, \(hex)")
        }
    }

    /// Landscape keeps one Tools button at every width, joined or split, and it opens every tool.
    func testLandscapeTucksEveryToolBehindTheToolsButton() throws {
        let prefs = CXLayoutPreferences(defaults: defaults)
        for (width, posture) in [(874, .phone), (678, .cover), (528, .cover), (951, .unfoldedWide)] as [(CGFloat, KeyboardPosture)] {
            for split in posture == .phone ? [false] : [false, true] {
                for hex in [HexKeyPlacement.stripTrailing, .stripLeading] {
                    prefs.foldedMode = split ? .split : .joined
                    prefs.unfoldedMode = split ? .split : .joined
                    let view = mountedKeyboard(width: width, posture: posture, hex: hex)
                    // iOS gives the unfolded wide screen the upright size class.
                    view.orientationOverride = posture == .unfoldedWide ? .portrait : .landscape
                    view.layoutIfNeeded()
                    view.refreshStrip()
                    let label = "\(width) pt \(posture) split \(split) \(hex)"
                    XCTAssertEqual(view.engine.layout.isSplit, split, label)
                    XCTAssertEqual(view.cxToolbar.style, .pinned, label)
                    XCTAssertEqual(view.cxToolbar.shownActions, [], label)
                    XCTAssertEqual(view.cxToolbar.frame.width, CXToolbarPlacement.buttonWidth, label)
                    XCTAssertEqual(view.stripView.alpha, 1, label)
                    for slot in try slotFramesInKeyboard(view) {
                        XCTAssertFalse(slot.intersects(view.cxToolbar.frame), label)
                    }
                    attachPicture(of: view, named: "Landscape closed, \(label)")

                    let rest = view.cxToolbar.frame
                    let tools = try center(of: "cx-toolbar-tools", in: view)
                    XCTAssertTrue(view.hitTest(tools, with: nil) === view.cxToolbar.control(id: "cx-toolbar-tools"), label)
                    view.cxToolbar.control(id: "cx-toolbar-tools")?.sendActions(for: .primaryActionTriggered)
                    XCTAssertTrue(view.cxToolbarState.trayOpen, label)
                    XCTAssertEqual(view.cxToolbar.shownActions, view.cxToolbar.actions, "every tool at \(label)")
                    XCTAssertEqual(view.stripView.alpha, split && width > 900 ? 1 : 0, "only the wide split has room beside the tray at \(label)")
                    view.cxToolbar.layoutIfNeeded()
                    let close = try XCTUnwrap(view.cxToolbar.control(id: "cx-toolbar-close"))
                    for action in view.cxToolbar.actions {
                        let button = try XCTUnwrap(view.cxToolbar.button(of: action))
                        let frame = button.convert(button.bounds, to: view)
                        XCTAssertTrue(view.cxToolbar.frame.insetBy(dx: -0.5, dy: -0.5).contains(frame), "\(action) shows without scrolling at \(label)")
                        XCTAssertFalse(frame.intersects(close.convert(close.bounds, to: view)), "\(action) clear of Close at \(label)")
                        XCTAssertTrue(view.hitTest(CGPoint(x: frame.midX, y: frame.midY), with: nil) === button, "\(action) takes its tap at \(label)")
                    }
                    XCTAssertFalse(view.cxToolbar.frame.intersects(view.hexKey.frame), "tray clear of the Hex key at \(label)")
                    XCTAssertTrue(rest.contains(try center(of: "cx-toolbar-close", in: view)), "Close is where Tools was at \(label)")
                    attachPicture(of: view, named: "Landscape open, \(label)")
                    view.cxToolbar.control(id: "cx-toolbar-close")?.sendActions(for: .primaryActionTriggered)
                    XCTAssertEqual(view.cxToolbar.style, .pinned, label)
                    XCTAssertEqual(view.stripView.alpha, 1, label)
                }
            }
        }
    }

    func testClassicModeShowsToolsOnlyWhileTheStripIsIdle() {
        let typing = mountedKeyboard(width: 390, posture: .phone, persistent: false)
        XCTAssertEqual(typing.cxToolbarState.placement?.kind, .classic)
        XCTAssertFalse(typing.engine.suggestions.isEmpty)
        XCTAssertTrue(typing.cxToolbar.isHidden, "predictions keep the strip")
        XCTAssertEqual(typing.stripView.contentInsets, .zero)

        let idle = mountedKeyboard(width: 390, posture: .phone, text: "", persistent: false)
        if idle.stripIsIdle {
            XCTAssertFalse(idle.cxToolbar.isHidden)
            XCTAssertEqual(idle.cxToolbar.style, .row)
            XCTAssertEqual(idle.stripView.alpha, 0, "the classic row takes the strip's place")
        }
        idle.cxToolbarPersistent = true
        idle.layoutIfNeeded()
        XCTAssertEqual(idle.cxToolbarState.placement?.kind, .pinned)
        XCTAssertFalse(idle.cxToolbar.isHidden)
        XCTAssertEqual(idle.stripView.alpha, 1)
    }

    func testToolsStepAsideForSensitiveFields() {
        let target = FixtureTextTarget(text: "")
        target.isSecureTextEntry = true
        let view = mountedKeyboard(width: 669, posture: .unfoldedTall, target: target)
        XCTAssertTrue(view.cxToolbar.isHidden)
        XCTAssertEqual(view.stripView.contentInsets, .zero, "the strip gets its whole width back")
        target.isSecureTextEntry = false
        view.refreshStrip()
        XCTAssertFalse(view.cxToolbar.isHidden)
        XCTAssertGreaterThan(view.stripView.contentInsets.left + view.stripView.contentInsets.right, 0)
    }

    /// Hex's own tools (Settings › Labs › Tools in the bar) take the same end of the bar, so they
    /// only come up while the CXKeys toolbar is off.
    func testHexsBarToolsWaitForTheCXKeysToolbarToBeOff() {
        let settings = FullKeyboardSettings()
        let before = settings.barTools
        defer { settings.barTools = before }
        settings.barTools = true
        let prefs = CXLayoutPreferences(defaults: defaults)
        let view = mountedKeyboard(width: 402, posture: .phone, hex: .stripTrailing)
        for toolbar in [true, false, true] {
            prefs.toolbarEnabled = toolbar
            view.syncSettings()
            view.layoutIfNeeded()
            view.refreshStrip()
            XCTAssertEqual(view.stripView.tools == nil, toolbar, "toolbar \(toolbar)")
            XCTAssertEqual(view.cxToolbar.isHidden, !toolbar, "toolbar \(toolbar)")
            XCTAssertEqual(view.engine.layout.stripToolsWidth, toolbar ? 0 : StripToolsView.cellWidth, "toolbar \(toolbar)")
        }
    }

    /// Hex's Labs › Delete slider among CXKeys' own: the crossed-out words stay clear of the tools
    /// and the classic row gives them the strip, the ruler keeps to its half at full thumb reach,
    /// and a glass theme's keys leave with the row.
    func testTheDeleteSliderFitsTheToolbarThumbReachAndGlass() throws {
        guard #available(iOS 26.0, *) else { throw XCTSkip("Native glass requires iOS 26") }
        CXLayoutPreferences(defaults: defaults).thumbReach = 1
        let cases: [(CGFloat, KeyboardPosture, Bool)] = [
            (390, .phone, true), (390, .phone, false), (669, .unfoldedTall, true), (951, .unfoldedWide, true),
        ]
        for (width, posture, persistent) in cases {
            let label = "\(width) pt \(posture), persistent \(persistent)"
            let view = mountedKeyboard(width: width, posture: posture, text: "See you Friday after ", persistent: persistent)
            let plane = view.plane
            plane.palette = FullKeyboardPalette(isDark: false, theme: .liquidGlass)
            plane.deleteSliderEnabled = true
            plane.layoutIfNeeded()
            let glass = try XCTUnwrap(plane.subviews.compactMap { $0 as? UIVisualEffectView }.first)
            func hiddenKeys() -> Int { glass.contentView.subviews.filter(\.isHidden).count }
            let delete = try XCTUnwrap(view.engine.layout.key(.delete)).frame
            let step = view.engine.layout.letterWidth
            func sample(_ words: CGFloat) -> TypingLogTouchSample {
                TypingLogTouchSample(point: CGPoint(x: delete.midX - words * step, y: delete.midY), timestamp: 0)
            }

            plane.began(id: 1, sample: sample(0))
            plane.moved(id: 1, sample: sample(2.2))
            view.layoutIfNeeded()
            plane.layoutIfNeeded()
            XCTAssertNotNil(plane.deleteSlider, label)
            XCTAssertFalse(view.stripView.deletedWords.isHidden, label)
            XCTAssertEqual(view.stripView.alpha, 1, "the crossed-out words show at \(label)")
            let words = view.stripView.deletedWords.convert(view.stripView.deletedWords.bounds, to: view)
            XCTAssertGreaterThan(words.width, 80, label)
            XCTAssertEqual(view.cxToolbar.isHidden, !persistent, label)
            if persistent { XCTAssertFalse(words.intersects(view.cxToolbar.frame), "clear of the tools at \(label)") }
            if view.engine.layout.isSplit {
                XCTAssertTrue(plane.deleteSliderKeys.allSatisfy { $0.midX > width / 2 }, "not the other half's keys")
            }
            XCTAssertGreaterThan(plane.deleteSliderKeys.count, 3, label)
            XCTAssertEqual(hiddenKeys(), plane.deleteSliderKeys.count, "no glass under the ruler at \(label)")
            attachPicture(of: view, named: "Delete slider at \(label)")

            plane.ended(id: 1, sample: sample(2.2))
            view.layoutIfNeeded()
            plane.layoutIfNeeded()
            XCTAssertEqual(hiddenKeys(), 0, "the glass comes back at \(label)")
            XCTAssertTrue(view.stripView.deletedWords.isHidden, label)
        }
    }
}
