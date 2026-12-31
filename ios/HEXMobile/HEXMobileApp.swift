import SwiftUI
import UIKit

@main
struct HEXMobileApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var dictation: DictationController
    @State private var openedFromKeyboard = Self.initialOpenedFromKeyboard
    @State private var showSetup = SettingsSnapshotFixture.showsSetupSheet
    @State private var openPage: SettingsPage?
    @State private var meetings = Self.meetingsController
    /// Counts the keyboard's Open Hex taps from the Hex key menu: each one shows Home.
    @State private var homeRequests = 0

    init() {
        CXGIFDeviceSetup.installIfProvided()
        #if CX_PERSONAL
        CXPersonalBridge.readClips()
        CXPersonalBridge.receiveReport()
        #else
        if let id = Bundle.main.bundleIdentifier, let shared = KeyboardBridge.sharedDefaults {
            let local = UserDefaults.standard.persistentDomain(forName: id) ?? [:]
            CXPersonalBridge.migratePreferences(local, into: shared)
        }
        #endif
        _dictation = State(initialValue: DictationController.shared)
        TypingLogSettings().turnOffOnce()
        #if DEBUG
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--cx-panel-fixture") || ProcessInfo.processInfo.arguments.contains("--cx-keys-fixture") { return }
        if ProcessInfo.processInfo.arguments.contains("--cx-tools-fixture") {
            let store = CXLibraryStore()
            if store.snippets().isEmpty {
                store.saveSnippets([CXSnippet(trigger: ";demo", body: "Review this change on {date}", folder: "Projects")])
            }
            return
        }
        #endif
        FullKeyboardSettings().applyLaunchArguments()
        TypingLogSettings().applyLaunchArguments()
        HinglishSettings().applyLaunchArguments()
        GreeklishSettings().applyLaunchArguments()
        TwoLanguageDictationSettings().applyLaunchArguments()
        ShowWhatGoesInSettings().applyLaunchArguments()
        ParakeetLiveWordsSettings().applyLaunchArguments()
        VoiceIsolationSettings().applyLaunchArguments()
        WhileDictatingAudioSettings().applyLaunchArguments()
        MultilingualParakeetSettings().applyLaunchArguments()
        KeyboardParakeetSettings().applyLaunchArguments()
        MeetingSettings().applyLaunchArguments()
        SettingsSnapshotFixture.applyDefaults()
        #endif
        KeyboardParakeetSettings().forgetUnavailableWithoutReason()
        HexInbox.sweep()
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil { CXSync.start() }
    }

    private static var meetingsController: MeetingsController {
        #if DEBUG
        if let scene = MeetingsFixture.controller {
            scene.go(to: MeetingsFixture.path)
            return scene
        }
        #endif
        return .shared
    }

    private static var initialOpenedFromKeyboard: Bool {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        guard let idx = args.firstIndex(of: "--snap-state"), idx + 1 < args.count else {
            return false
        }
        return args[idx + 1].hasPrefix("handoff-")
        #else
        return false
        #endif
    }

    #if DEBUG
    @ViewBuilder
    private var debugSnapshotView: some View {
        if let keyboardScene = KeyboardSnapshotStage.requestedScene {
            KeyboardSnapshotStage(scene: keyboardScene)
        } else if let fullKeyboardScene = FullKeyboardSnapshotStage.requestedScene {
            FullKeyboardSnapshotStage(scene: fullKeyboardScene)
        } else if let experimentsScene = ExperimentsSnapshotStage.requestedScene {
            ExperimentsSnapshotStage(scene: experimentsScene)
        } else if let hostedScene = HostedKeyboardConversationStage.requestedScene {
            HostedKeyboardConversationStage(scene: hostedScene, dictation: dictation)
        }
    }

    private static var hasDebugSnapshotScene: Bool {
        KeyboardSnapshotStage.requestedScene != nil
            || FullKeyboardSnapshotStage.requestedScene != nil
            || ExperimentsSnapshotStage.requestedScene != nil
            || HostedKeyboardConversationStage.requestedScene != nil
    }
    #endif

    var body: some Scene {
        WindowGroup {
            if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
                Color.clear
            } else {
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--cx-keys-fixture") {
                    let env = ProcessInfo.processInfo.environment
                    let width = Double(env["CX_WIDTH"] ?? "") ?? 390
                    CXKeyPreview(theme: KeyboardTheme(rawValue: env["CX_THEME"] ?? "") ?? .automatic,
                                 width: width, posture: width > 800 ? .unfoldedWide : width >= 650 ? .unfoldedTall : .cover,
                                 orientation: env["CX_LANDSCAPE"] == "1" ? .landscape : .portrait)
                        .frame(maxWidth: width)
                        .environment(\.colorScheme, env["CX_LIGHT"] == "1" ? .light : .dark)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Keyboard preview")
                        .accessibilityIdentifier("cx.theme.preview")
                } else if ProcessInfo.processInfo.arguments.contains("--cx-panel-fixture") {
                    CXToolPanelFixture()
                } else if ProcessInfo.processInfo.arguments.contains("--cx-tools-fixture") {
                    CXSettings()
                } else if ProcessInfo.processInfo.arguments.contains("--cx-proofread-fixture") {
                    CXProofreadFixture()
                } else if ProcessInfo.processInfo.arguments.contains("--cx-gif-live") {
                    CXGIFPane(selection: "", fullAccess: true, insert: { _ in }, close: {})
                        .frame(height: 285)
                } else if ProcessInfo.processInfo.arguments.contains("--cx-gif-fixture") {
                    GeometryReader { bounds in
                        let width = ProcessInfo.processInfo.environment["CX_GIF_WIDTH"].flatMap { Double($0) } ?? bounds.size.width
                        CXGIFPane.fixture()
                            .frame(width: width, height: ProcessInfo.processInfo.environment["CX_GIF_HEIGHT"].flatMap { Double($0) } ?? 285)
                            .scaleEffect(min(1, bounds.size.width / width))
                            .position(x: bounds.size.width / 2, y: bounds.size.height / 2)
                    }
                } else if Self.hasDebugSnapshotScene {
                    debugSnapshotView
                } else {
                    mainWindowContent
                }
                #else
                mainWindowContent
                #endif
            }
        }
    }

    @ViewBuilder
    private var mainWindowContent: some View {
        #if HEX_RESEARCH
        TypingLabView()
        #else
        ContentView(
            dictation: dictation,
            openedFromKeyboard: $openedFromKeyboard,
            showSetup: $showSetup,
            openPage: $openPage,
            homeRequests: homeRequests,
            meetings: meetings
        )
        #if DEBUG
        .overlay { MeetingsDemoTouch() }
        .task { await MeetingsDirector.shared.play(meetings) }
        #endif
        .onOpenURL { url in
            // What's new waits for an open that no link asked for.
            WhatsNew.openedByLink = true
            // A Hex words file from AirDrop, Files or Open in Hex: its review sheet.
            if HexInbox.open(url) { return }
            // The meeting's Live Activity.
            if url.scheme == HexMeetingActivityAttributes.url.scheme,
               url.host() == HexMeetingActivityAttributes.url.host() {
                guard MeetingSettings().isEnabled || meetings.activeID != nil else { return }
                openedFromKeyboard = false
                meetings.open()
                meetings.openFromLink()
                return
            }
            guard let request = KeyboardLaunchRequest(url: url) else { return }
            if case .setup = request {
                openedFromKeyboard = false
                showSetup = true
            } else if case .translationSettings = request {
                openedFromKeyboard = false
                openPage = .dictation
            } else if case .keyboardSettings = request {
                openedFromKeyboard = false
                openPage = .keyboard
            } else if case .home = request {
                openedFromKeyboard = false
                showSetup = false
                homeRequests += 1
            } else if case .pasteSettings = request {
                openedFromKeyboard = false
                openPage = .keyboard
                if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(settingsURL)
                }
            } else {
                openedFromKeyboard = true
            }
            dictation.handleKeyboardLaunch(request)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            #if CX_PERSONAL
            if phase == .active {
                CXPersonalBridge.readClips()
                CXPersonalBridge.receiveReport()
            } else {
                CXPersonalBridge.publishSettings()
            }
            #endif
            if phase == .background {
                // The next open counts as plain again unless a link comes with it.
                WhatsNew.openedByLink = false
                openedFromKeyboard = false
                meetings.saveNow()
                dictation.appMovedToBackground()
            } else if phase == .active {
                // Labs › Meetings: gives back what a crash left, and tries the sync folder again.
                if MeetingSettings().isEnabled {
                    meetings.open()
                    meetings.syncAll()
                } else if meetings.activeID == nil {
                    meetings.endStaleActivity()
                }
                dictation.endStaleLiveActivities()
                dictation.appBecameActive()
                // Settings › Dictation › Speech model in keyboard: picks its download up.
                dictation.startKeyboardParakeetDownloadIfWanted()
                // Settings › Labs › Smart context autocorrect: downloads its model on Wi-Fi.
                TypingLMDownload.shared.startAutomaticallyIfNeeded()
                // Settings › Labs › 14-language speech model: downloads on Wi-Fi when opted in.
                CohereNanoDownload.shared.startAutomaticallyIfNeeded()
            }
        }
        #endif
    }
}

#if DEBUG
/// Exercise the production surfaces with a private, resettable library.
private struct CXToolPanelFixture: View {
    let env = ProcessInfo.processInfo.environment
    let store: CXLibraryStore
    @State private var result = "Draft"

    init() {
        let name = "cx.tools.fixture"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        let library = CXLibraryStore(defaults: defaults)
        store = library
        if env["CX_EMPTY"] != "1" {
            library.saveSnippets([
                CXSnippet(trigger: ";eta", body: "I'll be there in ten minutes.", folder: "Personal"),
                CXSnippet(trigger: ";notes", body: "Here are the notes from our call.", folder: "Work"),
                CXSnippet(trigger: ";thanks", body: "Thanks for the quick reply!", folder: "Work"),
                CXSnippet(trigger: ";date", body: "Last updated on {date}.", folder: "Work")
            ])
        }
        library.saveLinks([CXLink(title: "Portfolio", url: "https://example.com/work"),
                           CXLink(title: "Projects", url: "https://github.com")])
        library.saveClips([CXClip(text: "Let's meet tomorrow morning."), CXClip(text: "Studio B, second floor")])
    }

    var body: some View {
        GeometryReader { bounds in
            let width = env["CX_WIDTH"].flatMap(Double.init) ?? 390
            VStack(spacing: 16) {
                Text(result).accessibilityIdentifier("cx.result")
                CXToolPanel(action: env["CX_TOOL"] ?? "snippets", fullAccess: true,
                            selection: env["CX_SELECTION"] ?? "", store: store, open: { _ in },
                            insert: { result = $0; return true }, close: { result = "Closed" })
                    .frame(width: width, height: env["CX_HEIGHT"].flatMap(Double.init) ?? 285)
                    .environment(\.cxOpaqueSurfaces, env["CX_SOLID"] == "1")
                    .environment(\.colorScheme, env["CX_LIGHT"] == "1" ? .light : .dark)
            }
            .scaleEffect(min(1, bounds.size.width / width))
            .position(x: bounds.size.width / 2, y: bounds.size.height / 2)
        }
    }
}

/// Exercise the same keyboard panel without a host selection or Full Access.
private struct CXProofreadFixture: View {
    @State private var draft = "I saw a apple and the the pear."
    var body: some View {
        VStack {
            Text(draft).accessibilityIdentifier("cx.draft")
            CXWritingPane(text: draft, translate: false, fullAccess: false) { draft = $0 }
                .frame(width: 375, height: 240)
        }
    }
}
#endif
