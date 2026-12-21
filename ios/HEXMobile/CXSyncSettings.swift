import SwiftUI

/// Settings page for iCloud sync. Push it from a NavigationStack: `NavigationLink { CXSyncSettings() }`.
struct CXSyncSettings: View {
    @Bindable private var engine: CXSyncEngine

    init(engine: CXSyncEngine = CXSync.engine) {
        self.engine = engine
    }

    var body: some View {
        Form {
            Section {
                Toggle("Sync with iCloud", isOn: $engine.isEnabled)
            } footer: {
                Text("Keeps snippets, links, custom commands and vocabulary the same on your devices and in CXKeys for Mac. Turning it on only adds items; nothing on this device is removed.")
            }

            Section {
                Toggle("Sync saved clips", isOn: $engine.clipsEnabled)
                    .disabled(!engine.isEnabled)
            } footer: {
                Text("Only clips you saved. CXKeys never reads your clipboard to sync it.")
            }

            if engine.isEnabled {
                Section("Status") {
                    if !engine.iCloudAvailable {
                        Label("Sign in to iCloud in Settings to sync.", systemImage: "exclamationmark.icloud")
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("Last synced") {
                        if let last = engine.lastSync {
                            Text(last, style: .relative)
                        } else {
                            Text("Not yet")
                        }
                    }
                    if let error = engine.lastError {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Button("Sync now") { engine.syncNow() }
                        .disabled(engine.isSyncing)
                }
            }
        }
        .navigationTitle("iCloud sync")
        .cxSettingsTint(.sync)
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview {
    NavigationStack { CXSyncSettings() }
}
