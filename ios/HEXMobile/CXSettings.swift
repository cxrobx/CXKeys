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
                    NavigationLink { CXLibrarySettings() } label: {
                        Label("Snippets, links and clips", systemImage: "square.stack")
                    }.accessibilityIdentifier("cx.library")
                    NavigationLink { CXWritingSettings() } label: {
                        Label("Writing and translation", systemImage: "text.badge.star")
                    }.accessibilityIdentifier("cx.writing")
                } footer: {
                    Text("Use the full keyboard for the tools row. Select text before tapping Rewrite, Translate or GIF. You can also search GIFs using a suggested topic.")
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
