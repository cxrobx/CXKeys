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
        defaults.set(["gif", "nope", "ai", "gif"], forKey: CXLayoutPreferences.Key.toolbarOrder)
        let order = CXLayoutPreferences(defaults: defaults).toolbarOrder
        XCTAssertEqual(Array(order.prefix(2)), [.gif, .ai])
        XCTAssertEqual(Set(order), Set(CXToolbarAction.allCases))
        XCTAssertEqual(order.count, CXToolbarAction.allCases.count)
    }

    func testHiddenActionsLeaveTheToolbar() {
        let prefs = CXLayoutPreferences(defaults: defaults)
        prefs.toolbarOrder = [.translate, .ai, .clipboard, .snippets, .links, .gif, .dictate]
        prefs.hiddenActions = [.ai, .gif]
        XCTAssertEqual(prefs.visibleActions, [.translate, .clipboard, .snippets, .links, .dictate])
    }

    func testToolbarIDsMatchCXToolsContract() {
        let ids = Set(CXToolbarAction.allCases.filter { $0 != .dictate }.map(\.rawValue))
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
}
