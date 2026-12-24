import SwiftUI

/// Settings › Layout: the keyboard toolbar's buttons (shown, hidden, order), the key theme,
/// key haptic intensity, and the Duo's split keyboard folded and unfolded with thumb reach.
/// Everything is saved to the App Group (`CXLayoutPreferences`, `FullKeyboardSettings`) and
/// the keyboard picks it up on its next settings sync, within a second.
struct CXLayoutSettings: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = CXLayoutSettingsModel()

    var body: some View {
        Form {
            themeSection
            toolbarSection
            hapticsSection
            duoSection
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Layout")
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model = CXLayoutSettingsModel() }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private var toolbarSection: some View {
        Section {
            Toggle("Show toolbar", isOn: $model.toolbarEnabled)
            Toggle("Keep tools beside suggestions", isOn: $model.toolbarPersistent)
                .disabled(!model.toolbarEnabled)
            ForEach(model.order) { action in
                HStack(spacing: 12) {
                    Image(systemName: action.symbol)
                        .frame(width: 24)
                        .foregroundStyle(model.hidden.contains(action) ? .secondary : .primary)
                    Text(action.title)
                        .foregroundStyle(model.hidden.contains(action) ? .secondary : .primary)
                    Spacer()
                    Toggle(action.title, isOn: model.visibility(of: action))
                        .labelsHidden()
                }
                .accessibilityElement(children: .combine)
            }
            .onMove { model.move(from: $0, to: $1) }
            .deleteDisabled(true)
            .disabled(!model.toolbarEnabled)
        } header: {
            Text("Toolbar")
        } footer: {
            if model.toolbarPersistent {
                Text("Tools stay beside the suggestions while you type: a Tools button on narrow screens and in landscape, or the first tools and More where there's room. On the iPhone Duo's split keyboard they sit over the other half. Drag to reorder; the first tools show first. Switch a tool off to hide it.")
            } else {
                Text("The toolbar takes the suggestion bar's place while you're not typing a word. Drag to reorder; switch a tool off to hide it.")
            }
        }
    }

    private var themeSection: some View {
        Section {
            Picker("Keyboard theme", selection: $model.theme) {
                ForEach(KeyboardTheme.allCases, id: \.self) { theme in
                    Text(theme.name).tag(theme)
                }
            }
            .pickerStyle(.menu)
            .accessibilityValue(Text(model.theme.name))
            .accessibilityIdentifier("cx.theme.\(model.theme.rawValue)")
            CXKeyPreview(theme: model.theme)
                .frame(maxWidth: 380)
                .frame(maxWidth: .infinity)
                .listRowInsets(EdgeInsets(top: 6, leading: 10, bottom: 10, trailing: 10))
                .accessibilityHidden(true)
        } footer: {
            if model.theme.isGlass {
                Text("Glass follows the app’s light or dark keyboard. Reduce Transparency and Increase Contrast use solid keys.")
            }
        }
    }

    private var hapticsSection: some View {
        Section {
            Toggle("Custom intensity", isOn: $model.customHaptics)
            if model.customHaptics {
                HStack(spacing: 12) {
                    Image(systemName: "iphone.radiowaves.left.and.right")
                        .foregroundStyle(.secondary)
                        .imageScale(.small)
                    Slider(value: $model.hapticIntensity, in: 0.1...1)
                        .accessibilityLabel("Haptic intensity")
                        .accessibilityValue(Text(model.hapticIntensity, format: .percent.precision(.fractionLength(0))))
                    Image(systemName: "iphone.radiowaves.left.and.right")
                        .foregroundStyle(.secondary)
                        .imageScale(.large)
                }
            }
        } header: {
            Text("Haptics")
        } footer: {
            Text("Off follows Keyboard › Strength. Haptics still need Keyboard › Haptics on.")
        }
    }

    private var duoSection: some View {
        Section {
            Picker("Folded", selection: $model.foldedMode) {
                ForEach(CXKeyboardSplitMode.allCases) { Text($0.title).tag($0) }
            }
            Picker("Unfolded", selection: $model.unfoldedMode) {
                ForEach(CXKeyboardSplitMode.allCases) { Text($0.title).tag($0) }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Thumb reach")
                Slider(value: $model.thumbReach, in: 0...1) {
                    Text("Thumb reach")
                } minimumValueLabel: {
                    Text("Edges").font(.caption).foregroundStyle(.secondary)
                } maximumValueLabel: {
                    Text("Center").font(.caption).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Split keyboard (iPhone Duo)")
        } footer: {
            Text("Tap the keyboard icon in the toolbar to split or join the keys. The cover and inner screens remember your choices separately. Automatic splits only when unfolded and upright. The cover needs landscape for a split. Thumb reach moves the split halves in toward your thumbs.")
        }
    }
}

/// The screen's state, written straight through to the App Group on every change.
@MainActor
@Observable
final class CXLayoutSettingsModel {
    private let prefs: CXLayoutPreferences
    private let keyboard: FullKeyboardSettings

    var toolbarEnabled: Bool { didSet { prefs.toolbarEnabled = toolbarEnabled } }
    var toolbarPersistent: Bool { didSet { prefs.toolbarPersistent = toolbarPersistent } }
    private(set) var order: [CXToolbarAction]
    private(set) var hidden: Set<CXToolbarAction>
    var theme: KeyboardTheme {
        didSet {
            keyboard.keyboardTheme = theme
            keyboard.keyboardThemesEnabled = theme != .automatic
        }
    }
    var customHaptics: Bool {
        didSet { prefs.hapticIntensity = customHaptics ? hapticIntensity : nil }
    }
    var hapticIntensity: Double {
        didSet { if customHaptics { prefs.hapticIntensity = hapticIntensity } }
    }
    var foldedMode: CXKeyboardSplitMode { didSet { prefs.foldedMode = foldedMode } }
    var unfoldedMode: CXKeyboardSplitMode { didSet { prefs.unfoldedMode = unfoldedMode } }
    var thumbReach: Double { didSet { prefs.thumbReach = thumbReach } }

    init(defaults: UserDefaults? = KeyboardBridge.sharedDefaults) {
        let prefs = CXLayoutPreferences(defaults: defaults)
        let keyboard = FullKeyboardSettings(defaults: defaults)
        self.prefs = prefs
        self.keyboard = keyboard
        toolbarEnabled = prefs.toolbarEnabled
        toolbarPersistent = prefs.toolbarPersistent
        order = prefs.toolbarOrder
        hidden = prefs.hiddenActions
        theme = keyboard.effectiveKeyboardTheme
        customHaptics = prefs.hapticIntensity != nil
        hapticIntensity = prefs.hapticIntensity ?? 0.6
        foldedMode = prefs.foldedMode
        unfoldedMode = prefs.unfoldedMode
        thumbReach = prefs.thumbReach
    }

    func visibility(of action: CXToolbarAction) -> Binding<Bool> {
        Binding(
            get: { !self.hidden.contains(action) },
            set: { shown in
                if shown { self.hidden.remove(action) } else { self.hidden.insert(action) }
                self.prefs.hiddenActions = self.hidden
            }
        )
    }

    func move(from source: IndexSet, to destination: Int) {
        order.move(fromOffsets: source, toOffset: destination)
        prefs.toolbarOrder = order
    }
}

/// Render the keyboard's own key plane, without a document or an input connection.
struct CXKeyPreview: View {
    let theme: KeyboardTheme
    var width: CGFloat = 390
    var posture: KeyboardPosture = .phone
    var orientation: KeyboardOrientation = .portrait
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let palette = FullKeyboardPalette(isDark: scheme == .dark, theme: theme,
                                          opaqueKeys: reduceTransparency || contrast == .increased)
        let layout = KeyboardLayout(width: width, orientation: orientation, showsGlobe: true,
                                    showsEmoji: true, posture: posture)
        let height = layout.keysAreaFrame.height + 6
        GeometryReader { geo in
            let scale = geo.size.width / width
            CXPreviewPlane(palette: palette, layout: layout)
                .frame(width: width, height: layout.totalHeight)
                .scaleEffect(scale, anchor: .topLeading)
                .offset(y: (4 - layout.keysAreaFrame.minY) * scale)
        }
        .aspectRatio(width / height, contentMode: .fit)
        .background(Color(uiColor: palette.backdrop))
        .clipShape(.rect(cornerRadius: 16, style: .continuous))
        .allowsHitTesting(false)
    }
}

private struct CXPreviewPlane: UIViewRepresentable {
    let palette: FullKeyboardPalette
    let layout: KeyboardLayout

    func makeUIView(context: Context) -> KeyboardKeyPlaneView {
        let engine = FullKeyboardEngine(target: DocumentProxyTextTarget { nil })
        engine.showsGlobe = true
        engine.showsEmoji = true
        let plane = KeyboardKeyPlaneView(engine: engine)
        plane.isUserInteractionEnabled = false
        plane.spaceLabel = "English"
        return plane
    }

    func updateUIView(_ view: KeyboardKeyPlaneView, context: Context) {
        view.engine.performBatchUpdates {
            view.engine.width = layout.width
            view.engine.orientation = layout.orientation
            view.engine.posture = layout.posture
        }
        view.palette = palette
        view.setNeedsDisplay()
    }
}
