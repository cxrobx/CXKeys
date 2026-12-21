import SwiftUI

/// An Xcode device launch may supply a private key for first-run setup. The
/// variable is consumed immediately. Only a nonsecret receipt enters Caches.
enum CXGIFDeviceSetup {
    static func installIfProvided() {
        for provider in [CXGIFProvider.giphy, .klipy] {
            let name = "CXKEYS_SETUP_" + provider.rawValue.uppercased()
            guard let value = getenv(name) else { continue }
            let token = String(cString: value)
            unsetenv(name)
            guard CXGIFCredentials.read(provider) == nil,
                  CXGIFCredentials.save(token, for: provider),
                  CXGIFCredentials.read(provider) == token else { continue }
            let receipt = URL.cachesDirectory.appendingPathComponent("cxkeys-\(provider.rawValue)-configured")
            try? Data("ok".utf8).write(to: receipt, options: .atomic)
        }
    }
}

struct CXGIFSettings: View {
    private let prefs = CXGIFPreferences()
    @State private var selected = CXGIFProvider.giphy
    @State private var configured = Set<CXGIFProvider>()
    @State private var editing: CXGIFProvider?
    @State private var online = false
    @State private var recent = true
    @State private var clear: CXGIFSection?

    var body: some View {
        Form {
            Section {
                ForEach(CXGIFProvider.allCases, id: \.self) { provider in
                    Button {
                        if configured.contains(provider) || provider == .commons {
                            selected = provider
                            prefs.preferred = provider
                        } else { editing = provider }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: provider == .commons ? "globe" : provider == .klipy ? "sparkles.rectangle.stack.fill" : "square.stack.3d.up.fill")
                                .foregroundStyle(.white).frame(width: 36, height: 36)
                                .background((provider == .giphy ? Color.indigo : provider == .klipy ? .pink : .teal).gradient, in: .rect(cornerRadius: 10))
                            VStack(alignment: .leading) {
                                Text(provider.title).foregroundStyle(Color.primary)
                                Text(provider.kinds.map(\.title).joined(separator: " · "))
                                    .font(.caption).foregroundStyle(Color.secondary)
                            }
                            Spacer()
                            if selected == provider { Image(systemName: "checkmark").bold() }
                            else if provider != .commons && !configured.contains(provider) { Text("Connect").font(.subheadline) }
                        }
                    }
                }
            } header: {
                Text("Search provider")
            } footer: {
                Text("One provider at a time. Opening GIFs requests trending results, or a featured search on Commons. Only submitted keywords are sent unless online suggestions are on.")
            }
            Section {
                Toggle("Online suggestions", isOn: $online)
                    .onChange(of: online) { _, value in prefs.onlineSuggestions = value }
                    .disabled(selected == .commons)
                Toggle("Remember recent picks", isOn: $recent)
                    .onChange(of: recent) { _, value in prefs.rememberRecent = value }
                Button("Clear recent picks", role: .destructive) { clear = .recent }
                Button("Clear favorites", role: .destructive) { clear = .favorites }
            } footer: {
                Text("Online suggestions send partial searches to the selected provider. Recent picks and favorites store IDs on this device. Turning off recent picks clears them. KLIPY receives a share event with the item, search term and a random app identifier when you copy.")
            }
            Section {
                ForEach([CXGIFProvider.giphy, .klipy], id: \.self) { provider in
                    Button { editing = provider } label: {
                        HStack {
                            Text(provider.title)
                            Spacer()
                            Text(configured.contains(provider) ? "Connected" : "Add key").foregroundStyle(Color.secondary)
                            Image(systemName: "chevron.right").font(.caption)
                        }
                    }
                }
            } header: {
                Text("Provider keys")
            } footer: {
                Text("Keys stay in the Keychain on this iPhone. Allow Full Access for CXKeys to search and copy. Hold a result for favorites and links.")
            }
        }
        .navigationTitle("GIF search")
        .cxSettingsTint(.gif)
        .onAppear(perform: reload)
        .sheet(item: $editing, onDismiss: reload) { provider in
            CXGIFConnection(provider: provider, connected: configured.contains(provider))
        }
        .confirmationDialog("Clear \(clear == .favorites ? "favorites" : "recent picks") for all providers?",
                            isPresented: Binding(get: { clear != nil }, set: { if !$0 { clear = nil } }),
                            titleVisibility: .visible, presenting: clear) { section in
            Button("Clear", role: .destructive) { prefs.clear(section) }
        }
    }

    private func reload() {
        configured = Set(CXGIFProvider.allCases.filter { CXGIFCredentials.read($0) != nil })
        selected = prefs.effective(available: configured.contains)
        online = prefs.onlineSuggestions
        recent = prefs.rememberRecent
    }
}

extension CXGIFProvider: Identifiable { var id: String { rawValue } }

private struct CXGIFConnection: View {
    let provider: CXGIFProvider
    let connected: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var error: String?
    @State private var checking = false
    @State private var disconnect = false
    @State private var checkTask: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let url = provider.dashboard { Link("Open developer dashboard", destination: url) }
                    SecureField(connected ? "Replacement API key" : "iOS API key", text: $key)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button(checking ? "Checking…" : "Verify and use \(provider.title)") {
                        checking = true
                        error = nil
                        let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
                        checkTask = Task {
                            defer { checking = false }
                            do {
                                _ = try await CXGIFService.fetch(provider: provider, kind: .gif, query: "", page: 1, key: value)
                                try Task.checkCancellation()
                                guard CXGIFCredentials.save(value, for: provider) else {
                                    self.error = "Couldn’t save to Keychain."
                                    return
                                }
                                CXGIFPreferences().preferred = provider
                                dismiss()
                            } catch {
                                if !Task.isCancelled { self.error = "Couldn’t verify. Check the key, connection and request limit." }
                            }
                        }
                    }.disabled(key.isEmpty || checking)
                    if let error { Text(error).foregroundStyle(.red) }
                } footer: {
                    Text("Use a dedicated iOS key for CXKeys. Verification requests one page of trending GIFs.")
                }
                if connected {
                    Button("Disconnect", role: .destructive) { disconnect = true }.disabled(checking)
                }
            }
            .navigationTitle(provider.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onDisappear { checkTask?.cancel(); key = "" }
            .confirmationDialog("Remove this key from your iPhone?", isPresented: $disconnect, titleVisibility: .visible) {
                Button("Disconnect", role: .destructive) {
                    if CXGIFCredentials.save(nil, for: provider) { dismiss() }
                    else { error = "Couldn’t remove the key." }
                }
            }
        }
    }
}
