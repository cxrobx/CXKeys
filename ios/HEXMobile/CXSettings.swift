import SwiftUI

struct CXSettings: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink { CXLibrarySettings() } label: {
                        CXSettingsRowLabel(title: "Library", detail: "Snippets, links and clips",
                                           symbol: "square.stack.fill")
                    }.accessibilityIdentifier("cx.library")
                    NavigationLink { CXWritingSettings() } label: {
                        CXSettingsRowLabel(title: "Writing", detail: "Rewrite, proofread, translate",
                                           symbol: "wand.and.stars")
                    }.accessibilityIdentifier("cx.writing")
                    NavigationLink { CXGIFSettings() } label: {
                        CXSettingsRowLabel(title: "GIF search", detail: "Providers, favorites, recents",
                                           symbol: "play.rectangle.fill")
                    }.accessibilityIdentifier("cx.gifSettings")
                } header: {
                    Text("Tools")
                } footer: {
                    Text("Select text, then tap AI to rewrite or proofread offline. On narrow keyboards, tap the grid to see every tool.")
                }
                Section {
                    NavigationLink { CXLayoutSettings() } label: {
                        CXSettingsRowLabel(title: "Toolbar and layout", detail: "Order, theme, haptics",
                                           symbol: "keyboard.fill")
                    }.accessibilityIdentifier("cx.layout")
                    NavigationLink { CXPredictionSettings() } label: {
                        CXSettingsRowLabel(title: "Predictions", detail: "Suggestions and vocabulary",
                                           symbol: "text.bubble.fill")
                    }.accessibilityIdentifier("cx.predictions")
                } header: {
                    Text("Typing")
                }
                Section {
                    NavigationLink { CXSyncSettings() } label: {
                        CXSettingsRowLabel(title: "Mac and iCloud", detail: "Sync is optional",
                                           symbol: "icloud.fill")
                    }.accessibilityIdentifier("cx.sync")
                } footer: {
                    #if CX_PERSONAL
                    if SpeechModelStore.bundledV2 != nil {
                        Text("Parakeet V2 is included for English dictation. Check its status in Settings → Dictation. Allow Full Access to share keyboard settings.")
                    } else {
                        Text("This build uses Apple Speech in the keyboard. Allow Full Access to load your tools when you switch apps.")
                    }
                    #else
                    Text("Your dictation audio stays on this iPhone.")
                    #endif
                }
            }
            .listSectionSpacing(.compact)
            .navigationTitle("Keyboard tools")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

struct CXSettingsRowLabel: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    let symbol: String

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: 36, height: 36)
                .cxGlass(in: .circle, interactive: false)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium)).foregroundStyle(.primary)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}
