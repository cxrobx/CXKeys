import SwiftUI

/// Hex › Writing: which model answers the keyboard's writing pane, the optional endpoint and
/// its token, the user's style, and custom commands. Everything but the token is in the App
/// Group (`CXWritingStore`); the token goes only to the Keychain and is never shown again.
struct CXWritingSettings: View {
    @State private var config = CXWritingStore().provider
    @State private var style = CXWritingStore().style
    @State private var commands = CXWritingStore().customCommands
    @State private var tokenDraft = ""
    @State private var hasToken = CXWritingKeychain.hasToken
    @State private var editing: CXWritingCommand?
    @State private var testState: TestState = .idle
    private let onDevice = CXWritingEngine.onDeviceAvailable

    private enum TestState: Equatable {
        case idle, running, ok(String), failed(String)
    }

    var body: some View {
        Form {
            engineSection
            if config.engine != .onDevice { endpointSection }
            styleSection
            commandsSection
            builtinsSection
        }
        .navigationTitle("Writing")
        .cxSettingsTint(.ai)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: config) { previous, value in
            if previous.baseURL != value.baseURL { tokenDraft = "" }
            testState = .idle
            var saved = value
            if value.completionsURL == nil { saved.baseURL = "" }
            CXWritingStore().provider = saved
        }
        .onChange(of: style) { _, value in CXWritingStore().style = value }
        .sheet(item: $editing) { command in
            NavigationStack {
                CXWritingCommandEditor(command: command) { saved in
                    if let index = commands.firstIndex(where: { $0.id == saved.id }) {
                        commands[index] = saved
                    } else {
                        commands.append(saved)
                    }
                    CXWritingStore().customCommands = commands
                }
            }
        }
    }

    private var engineSection: some View {
        Section {
            Picker("Model", selection: $config.engine) {
                Text("Automatic").tag(CXWritingEngineChoice.automatic)
                Text("On this iPhone").tag(CXWritingEngineChoice.onDevice)
                Text("My endpoint").tag(CXWritingEngineChoice.endpoint)
            }
            LabeledContent("Apple Intelligence", value: onDevice ? "Ready" : "Not available")
        } footer: {
            Text("Automatic uses Apple Intelligence on this iPhone when it's ready, and your endpoint otherwise. On-device text never leaves the iPhone.")
        }
    }

    private var endpointSection: some View {
        Section {
            TextField("https://your-mac.example.ts.net/v1", text: $config.baseURL)
                .keyboardType(.URL)
                .textContentType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField("Model name", text: $config.model)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Toggle("Send a token", isOn: $config.usesToken)
            if config.usesToken {
                SecureField(hasToken ? "Token saved — type to replace" : "Token", text: $tokenDraft)
                    .textContentType(.password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit(saveToken)
                HStack {
                    Button("Save token", action: saveToken).disabled(tokenDraft.isEmpty || config.completionsURL == nil)
                    Spacer()
                    if hasToken {
                        Button("Remove", role: .destructive) {
                            CXWritingKeychain.deleteToken()
                            hasToken = CXWritingKeychain.hasToken
                        }
                    }
                }
                .buttonStyle(.borderless)
            }
            Button(action: testEndpoint) {
                HStack {
                    Text("Test endpoint")
                    Spacer()
                    switch testState {
                    case .idle: EmptyView()
                    case .running: ProgressView()
                    case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                    }
                }
            }
            .disabled(!config.isEndpointConfigured || testState == .running)
            if case .failed(let message) = testState {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("Endpoint")
        } footer: {
            if !config.baseURL.isEmpty, config.completionsURL == nil {
                Text("Use an https address with no username, password, or query in it.")
                    .foregroundStyle(.red)
            } else {
                Text("Any OpenAI-compatible server over HTTPS, such as a Mac on your tailnet (no token needed) or a cloud provider. The keyboard needs Full Access to reach it. The saved token only works with the endpoint where you saved it. Remote requests send selected text and instructions to that server.")
            }
        }
    }

    private var styleSection: some View {
        Section {
            TextField("Short sentences, lowercase, friendly, no emoji…", text: $style, axis: .vertical)
                .lineLimit(2...6)
        } header: {
            Text("My style")
        } footer: {
            Text("Describe how you write. The My style command rewrites text to match.")
        }
    }

    private var commandsSection: some View {
        Section {
            ForEach(commands) { command in
                Button { editing = command } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(command.name).foregroundStyle(.primary)
                        Text(command.prompt).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
            }
            .onDelete { offsets in
                commands.remove(atOffsets: offsets)
                CXWritingStore().customCommands = commands
            }
            .onMove { from, to in
                commands.move(fromOffsets: from, toOffset: to)
                CXWritingStore().customCommands = commands
            }
            Button {
                editing = CXWritingCommand(name: "", prompt: "")
            } label: {
                Label("Add command", systemImage: "plus")
            }
        } header: {
            Text("Custom commands")
        } footer: {
            Text("Each command is an instruction for the selected text. They appear after the built-ins in the keyboard.")
        }
    }

    private var builtinsSection: some View {
        Section("Built-in") {
            ForEach(CXWritingBuiltin.all(style: style.isEmpty ? " " : style)) { command in
                Text(command.name).foregroundStyle(.secondary)
            }
        }
    }

    private func saveToken() {
        guard !tokenDraft.isEmpty else { return }
        guard let endpoint = config.completionsURL else { return }
        if !CXWritingKeychain.setToken(tokenDraft, for: endpoint) {
            testState = .failed("Could not save the token to Keychain.")
        }
        tokenDraft = ""
        hasToken = CXWritingKeychain.hasToken
    }

    private func testEndpoint() {
        var probe = config
        probe.engine = .endpoint
        testState = .running
        Task { @MainActor in
            do {
                let output = try await CXWritingEngine.run(
                    instructions: CXWritingPrompt.instructions(for: CXWritingBuiltin.grammar),
                    text: "this are a test", config: probe, fullAccess: true
                )
                testState = .ok(output)
            } catch let error as CXWritingError {
                testState = .failed(error.message)
            } catch {
                testState = .failed(CXWritingError.network.message)
            }
        }
    }
}

/// Edits one custom command's name and prompt.
struct CXWritingCommandEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: CXWritingCommand
    let save: (CXWritingCommand) -> Void

    init(command: CXWritingCommand, save: @escaping (CXWritingCommand) -> Void) {
        _draft = State(initialValue: command)
        self.save = save
    }

    var body: some View {
        Form {
            Section("Name") {
                TextField("Make it warmer", text: $draft.name)
                    .onChange(of: draft.name) { _, value in
                        if value.count > CXWritingCommand.maxNameLength {
                            draft.name = String(value.prefix(CXWritingCommand.maxNameLength))
                        }
                    }
            }
            Section {
                TextField("Rewrite the text so it sounds warmer and more personal.", text: $draft.prompt, axis: .vertical)
                    .lineLimit(4...12)
            } header: {
                Text("Instruction")
            } footer: {
                Text("The selected text is sent along with this, so you don't need a placeholder.")
            }
        }
        .navigationTitle(draft.name.isEmpty ? "New command" : draft.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    draft.prompt = draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
                    save(draft)
                    dismiss()
                }
                .disabled(!draft.isValid)
            }
        }
    }
}

#Preview {
    NavigationStack { CXWritingSettings() }
}
