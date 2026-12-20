import Foundation
import Security

/// The personal provisioning profile can share Keychain items but has no shared
/// filesystem. Use per-device items only, and never read Keychain on each keystroke.
/// App Group builds continue to use Hex's normal settings and speech-model paths.
nonisolated enum CXPersonalBridge {
    static var group: String {
        #if CX_PERSONAL
        Bundle.main.object(forInfoDictionaryKey: "CXKeychainGroup") as? String ?? ""
        #else
        KeyboardBridge.appGroup
        #endif
    }

    // Keyboard measurements and load state must never be overwritten by stale host settings.
    static let modelReportKeys = [
        KeyboardParakeetSettings.keyboardLimitKey, KeyboardParakeetSettings.keyboardStateKey,
        KeyboardParakeetSettings.keyboardStateAtKey, KeyboardParakeetSettings.keyboardStateReasonKey,
        KeyboardParakeetSettings.keyboardStateFreeKey, KeyboardParakeetSettings.keyboardStateMultilingualKey
    ]

    static func isPreference(_ key: String) -> Bool {
        guard !modelReportKeys.contains(key) else { return false }
        return key.hasPrefix("cxlayout.") || key.hasPrefix("settings.") ||
            key.hasPrefix("experiments.") || key.hasPrefix("cx.writing.") ||
            ["cx.gif.provider", "cx.gif.suggestions", "cx.gif.recent", "cx.snippets", "cx.links", "cx.commands", "customVocabulary.terms",
             "app.microphoneAllowed"].contains(key)
    }

    /// Build 2 used the host's private defaults. Import user choices before the first
    /// dictation controller is created. Never replay old session, permission or load state.
    static func migratePreferences(_ local: [String: Any], into shared: UserDefaults) {
        let marker = "cx.migratedPersonalPreferences"
        guard !shared.bool(forKey: marker) else { return }
        for (key, value) in local where isPreference(key) || key == "cx.clips" {
            guard key != "app.microphoneAllowed",
                  key != MultilingualParakeetSettings.enabledKey,
                  !key.hasPrefix(KeyboardParakeetSettings.enabledKey + "."),
                  shared.object(forKey: key) == nil else { continue }
            shared.set(value, forKey: key)
        }
        if shared.object(forKey: MultilingualParakeetSettings.enabledKey) == nil {
            MultilingualParakeetSettings(defaults: shared).isEnabled = true
        }
        shared.set(true, forKey: marker)
    }

    #if CX_PERSONAL
    private static func query(_ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.cx.cxkeys.personal",
         kSecAttrAccount as String: name, kSecAttrAccessGroup as String: group]
    }

    static func read(_ name: String) -> Data? {
        var request = query(name)
        request[kSecReturnData as String] = true
        var value: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &value) == errSecSuccess else { return nil }
        return value as? Data
    }

    @discardableResult
    static func write(_ data: Data, to name: String) -> Bool {
        var request = query(name)
        let fields = [kSecValueData as String: data]
        let status = SecItemUpdate(request as CFDictionary, fields as CFDictionary)
        if status != errSecItemNotFound { return status == errSecSuccess }
        request[kSecValueData as String] = data
        request[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(request as CFDictionary, nil) == errSecSuccess
    }

    static func publishSettings() {
        let values = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") ?? [:]
        let filtered = values.filter { isPreference($0.key) }
        if let data = try? PropertyListSerialization.data(fromPropertyList: filtered, format: .binary, options: 0) {
            write(data, to: "preferences")
        }
    }

    static func readSettings() {
        guard let data = read("preferences"),
              let dictionary = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return }
        let defaults = UserDefaults.standard
        let local = defaults.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") ?? [:]
        for key in local.keys where isPreference(key) && dictionary[key] == nil {
            defaults.removeObject(forKey: key)
        }
        for (key, value) in dictionary where isPreference(key) {
            if key == KeyboardParakeetSettings.purgeCompiledKey,
               KeyboardParakeetSettings().keyboardState?.state == .ready { continue }
            if !(local[key] as? NSObject == value as? NSObject) { defaults.set(value, forKey: key) }
        }
        readClips()
    }

    static func readClips() {
        guard let data = read("clips"), data != UserDefaults.standard.data(forKey: "cx.clips") else { return }
        UserDefaults.standard.set(data, forKey: "cx.clips")
    }

    static func publishModelReport() {
        guard SpeechModelStore.bundledV2 != nil, Bundle.main.bundleURL.pathExtension == "appex" else { return }
        var report: [String: Any] = [:]
        for key in modelReportKeys { report[key] = UserDefaults.standard.object(forKey: key) }
        if let data = try? PropertyListSerialization.data(fromPropertyList: report, format: .binary, options: 0) {
            write(data, to: "modelStatus")
        }
    }

    static func receiveReport() {
        if SpeechModelStore.bundledV2 != nil, let data = read("modelStatus"),
           let report = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            for key in modelReportKeys { UserDefaults.standard.set(report[key], forKey: key) }
            if report[KeyboardParakeetSettings.keyboardStateKey] as? String == "ready" {
                KeyboardParakeetSettings().purgesCompiled = false
            }
        }
        guard let data = read("access"),
              let report = try? JSONDecoder().decode(KeyboardFullAccessReport.self, from: data) else { return }
        UserDefaults.standard.set(data, forKey: report.isOn ? "keyboard.fullAccessOn" : "keyboard.fullAccessOff")
        if report.isOn { UserDefaults.standard.set(report.at, forKey: "keyboard.fullAccessSeenAt") }
    }
    #endif
}
