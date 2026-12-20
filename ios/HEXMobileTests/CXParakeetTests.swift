import XCTest
@testable import HEX

final class CXParakeetTests: XCTestCase {
    func testStatusIsNeverReplayedAsAPreference() {
        for key in CXPersonalBridge.modelReportKeys {
            XCTAssertFalse(CXPersonalBridge.isPreference(key))
        }
        XCTAssertTrue(CXPersonalBridge.isPreference(KeyboardParakeetSettings.enabledKey))
    }

    #if CX_PERSONAL
    func testInstalledModelMatchesKeyboardPlan() throws {
        let model = SpeechModelStore.bundledV2
        if model == nil {
            XCTAssertFalse(KeyboardParakeetSettings().isEnabled)
            XCTAssertEqual(KeyboardParakeetPlan.current(), .off)
            return
        }
        let folder = try XCTUnwrap(model)
        XCTAssertEqual(folder.deletingLastPathComponent().lastPathComponent, "HEXKeyboard.appex")
        for component in ["Encoder", "Preprocessor", "Decoder", "JointDecision"] {
            let path = folder.appendingPathComponent("\(component).mlmodelc/weights/weight.bin")
            XCTAssertGreaterThan(try path.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0, 0)
        }
        let vocabulary = try Data(contentsOf: folder.appendingPathComponent("parakeet_vocab.json"))
        XCTAssertFalse(try JSONDecoder().decode([String: String].self, from: vocabulary).isEmpty)
        let suite = "cx.parakeet.\(UUID())"
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let settings = KeyboardParakeetSettings(defaults: prefs)
        func choice() -> KeyboardParakeetPlan.Model? {
            KeyboardParakeetPlan.current(defaults: prefs, preferred: ["en-US"], physicalMemory: 8 << 30).modelChoice?.model
        }
        XCTAssertEqual(choice(), .parakeetV2)
        settings.isEnabled = false
        XCTAssertNil(choice())
        settings.isEnabled = true
        settings.recordKeyboardLimit(32 << 20)
        XCTAssertNil(choice())
    }
    #endif
}
