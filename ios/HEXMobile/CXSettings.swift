import SwiftUI

struct CXSettings: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink { CXLayoutSettings() } label: {
                        Label("Toolbar and layout", systemImage: "keyboard")
                    }.accessibilityIdentifier("cx.layout")
                    NavigationLink { CXPredictionSettings() } label: {
                        Label("Predictions and vocabulary", systemImage: "text.bubble")
                    }.accessibilityIdentifier("cx.predictions")
                    NavigationLink { CXLibrarySettings() } label: {
                        Label("Snippets, links and clips", systemImage: "square.stack")
                    }.accessibilityIdentifier("cx.library")
                    NavigationLink { CXGIFSettings() } label: {
                        Label("GIF search", systemImage: "rectangle.stack.badge.play")
                    }.accessibilityIdentifier("cx.gifSettings")
                    NavigationLink { CXWritingSettings() } label: {
                        Label("Writing and translation", systemImage: "text.badge.star")
                    }.accessibilityIdentifier("cx.writing")
                } footer: {
                    Text("Select text, then tap AI to rewrite it or proofread English offline. Translate and GIF search can use the same selection. On narrow keyboards, tap the grid to see all tools.")
                }
                Section {
                    NavigationLink { CXSyncSettings() } label: {
                        Label("Mac and iCloud", systemImage: "icloud")
                    }.accessibilityIdentifier("cx.sync")
                } footer: {
                    #if CX_PERSONAL
                    if SpeechModelStore.bundledV2 != nil {
                        Text("Parakeet V2 is included for English dictation. Check its status in Settings → Dictation. Allow Full Access to share keyboard settings.")
                    } else {
                        Text("This build uses Apple Speech in the keyboard. Allow Full Access to load your tools when you switch apps. Sync is optional.")
                    }
                    #else
                    Text("Sync is optional. Your dictation audio stays on this iPhone.")
                    #endif
                }
            }
            .navigationTitle("Keyboard tools")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
