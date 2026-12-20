import XCTest
@testable import HEX

final class CXParakeetTests: XCTestCase {
    func testStatusIsNeverReplayedAsAPreference() {
        for key in CXPersonalBridge.modelReportKeys {
            XCTAssertFalse(CXPersonalBridge.isPreference(key))
        }
        XCTAssertTrue(CXPersonalBridge.isPreference(KeyboardParakeetSettings.enabledKey))
    }

    func testUpgradeSelectsUltraAndPreservesUserData() throws {
        let name = "cx.upgrade.\(UUID())"
        let prefs = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { prefs.removePersistentDomain(forName: name) }
        prefs.set("existing", forKey: "cx.writing.style")
        let old: [String: Any] = [
            "cx.writing.style": "old", "cx.snippets": Data("[]".utf8), "cxlayout.toolbarEnabled": false,
            "keyboard.snapshot": "old", KeyboardParakeetSettings.keyboardLimitKey: 1,
            MultilingualParakeetSettings.enabledKey: false, "app.microphoneAllowed": true
        ]
        CXPersonalBridge.migratePreferences(old, into: prefs)
        XCTAssertEqual(prefs.string(forKey: "cx.writing.style"), "existing")
        XCTAssertEqual(prefs.data(forKey: "cx.snippets"), Data("[]".utf8))
        XCTAssertEqual(prefs.object(forKey: "cxlayout.toolbarEnabled") as? Bool, false)
        XCTAssertNil(prefs.object(forKey: "keyboard.snapshot"))
        XCTAssertNil(prefs.object(forKey: "app.microphoneAllowed"))
        XCTAssertNil(KeyboardParakeetSettings(defaults: prefs).keyboardLimit)
        let settings = MultilingualParakeetSettings(defaults: prefs)
        XCTAssertTrue(settings.isEnabled)
        for language in ["en-US", "es-ES", "fr-FR", "ja-JP"] {
            LanguageSettings(defaults: prefs).chooseDictationLanguage(language)
            let plan = KeyboardParakeetPlan.current(defaults: prefs, preferred: [language],
                physicalMemory: 8 << 30, v2Downloaded: false, ultraDownloaded: true)
            XCTAssertEqual(plan.modelChoice?.model, language == "ja-JP" ? nil : .parakeetUltra)
        }
        settings.isEnabled = false
        prefs.removeObject(forKey: "cx.snippets")
        CXPersonalBridge.migratePreferences(old, into: prefs)
        XCTAssertFalse(settings.isEnabled)
        XCTAssertNil(prefs.object(forKey: "cx.snippets"))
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
