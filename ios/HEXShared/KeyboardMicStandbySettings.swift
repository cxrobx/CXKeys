import Foundation

/// Settings › Dictation › Microphone › Mic on with keyboard, in the shared App Group so the
/// keyboard reads it. Off by default. While on, in-keyboard dictation opens the microphone as
/// the keyboard shows (`KeyboardLocalDictation.openMicrophoneIfWanted`), without recording, so
/// even the first dictation starts at once instead of losing its first word while WebKit opens
/// the microphone. iOS's orange dot shows while it is open. It is skipped while other audio
/// plays (WebKit's capture would pause it) and while a car or Bluetooth audio is connected.
nonisolated struct KeyboardMicStandbySettings {
    static let enabledKey = "settings.keyboardMicStandby"

    private let defaults: UserDefaults?

    init(defaults: UserDefaults? = KeyboardBridge.sharedDefaults) {
        self.defaults = defaults
    }

    var isEnabled: Bool {
        get { defaults?.bool(forKey: Self.enabledKey) ?? false }
        nonmutating set { defaults?.set(newValue, forKey: Self.enabledKey) }
    }
}
