import Foundation
import Security
#if canImport(FoundationModels)
import FoundationModels
#endif

/// The optional endpoint token. Stored only in the Keychain, in the App Group's access group so
/// the keyboard (with Full Access) can read it. Never logged, never in UserDefaults, never a
/// default value. Hex sets it from a SecureField; nothing reads it back into the UI.
nonisolated enum CXWritingKeychain {
    private static let service = "cx.writing.endpoint"
    private static let account = "bearer"

    private static func base() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessGroup as String: CXPersonalBridge.group,
        ]
    }

    static var hasToken: Bool {
        var query = base()
        query[kSecReturnAttributes as String] = true
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    static func token(for endpoint: URL?) -> String? {
        guard let endpoint else { return nil }
        var query = base()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let entry = try? JSONDecoder().decode([String: String].self, from: data),
              entry["endpoint"] == endpoint.absoluteString else { return nil }
        return entry["value"]
    }

    @discardableResult
    static func setToken(_ value: String, for endpoint: URL) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return deleteToken() }
        guard let data = try? JSONEncoder().encode(["value": trimmed, "endpoint": endpoint.absoluteString]) else { return false }
        let updated = SecItemUpdate(base() as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard updated == errSecItemNotFound else { return updated == errSecSuccess }
        var add = base()
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    @discardableResult
    static func deleteToken() -> Bool {
        let status = SecItemDelete(base() as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

/// Why a run produced no text. User-facing messages; never include the text, URL, or token.
nonisolated enum CXWritingError: Error, Equatable, Sendable {
    case emptyText
    case noEngine
    case needsFullAccess
    case onDeviceUnavailable
    case endpointRejected(Int)
    case unauthorized
    case network
    case timedOut
    case emptyResponse
    case translationUnavailable

    var message: String {
        switch self {
        case .emptyText: "Select or type some text first."
        case .noEngine: "Turn on Apple Intelligence or set up an endpoint in CXKeys › Keyboard tools › Writing."
        case .needsFullAccess: "The endpoint needs Full Access for CXKeys Keyboard."
        case .onDeviceUnavailable: "Apple Intelligence isn't ready on this iPhone."
        case .endpointRejected(let code): "The endpoint answered with an error (\(code))."
        case .unauthorized: "The endpoint refused the token. Update it in CXKeys › Keyboard tools › Writing."
        case .network: "Couldn't reach the endpoint."
        case .timedOut: "The model took too long."
        case .emptyResponse: "The model returned nothing."
        case .translationUnavailable: "Translation isn't available for this language here."
        }
    }
}

nonisolated enum CXWritingRoute: Equatable, Sendable {
    case onDevice, endpoint
}

nonisolated enum CXWritingEngine {
    static var onDeviceAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability { return true }
        }
        #endif
        return false
    }

    /// Picks the model for this run, or why none can answer.
    static func route(
        config: CXWritingProviderConfig,
        onDevice: Bool,
        fullAccess: Bool
    ) -> Result<CXWritingRoute, CXWritingError> {
        switch config.engine {
        case .onDevice:
            return onDevice ? .success(.onDevice) : .failure(.onDeviceUnavailable)
        case .endpoint:
            guard config.isEndpointConfigured else { return .failure(.noEngine) }
            return fullAccess ? .success(.endpoint) : .failure(.needsFullAccess)
        case .automatic:
            if onDevice { return .success(.onDevice) }
            guard config.isEndpointConfigured else { return .failure(.noEngine) }
            return fullAccess ? .success(.endpoint) : .failure(.needsFullAccess)
        }
    }

    @MainActor
    static func run(
        instructions: String,
        text: String,
        config: CXWritingProviderConfig,
        fullAccess: Bool
    ) async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw CXWritingError.emptyText }
        let route = try route(config: config, onDevice: onDeviceAvailable, fullAccess: fullAccess).get()
        let raw: String
        switch route {
        case .onDevice: raw = try await runOnDevice(instructions: instructions, text: trimmed)
        case .endpoint: raw = try await runEndpoint(instructions: instructions, text: trimmed, config: config)
        }
        let cleaned = CXWritingPrompt.clean(raw)
        guard !cleaned.isEmpty else { throw CXWritingError.emptyResponse }
        return cleaned
    }

    @MainActor
    private static func runOnDevice(instructions: String, text: String) async throws -> String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let session = LanguageModelSession(model: .default, instructions: instructions)
            do {
                return try await session.respond(
                    to: text,
                    options: GenerationOptions(temperature: 0.3, maximumResponseTokens: 1200)
                ).content
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw CXWritingError.onDeviceUnavailable
            }
        }
        #endif
        throw CXWritingError.onDeviceUnavailable
    }

    // MARK: OpenAI-compatible endpoint

    struct ChatRequest: Encodable {
        struct Message: Encodable { let role: String; let content: String }
        let model: String
        let messages: [Message]
        let temperature: Double
        let stream: Bool
    }

    struct ChatResponse: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable { let content: String? }
            let message: Message
        }
        let choices: [Choice]
    }

    static func makeRequest(
        instructions: String,
        text: String,
        config: CXWritingProviderConfig,
        token: String?
    ) throws -> URLRequest {
        guard let url = config.completionsURL else { throw CXWritingError.noEngine }
        var request = URLRequest(url: url, timeoutInterval: 45)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if config.usesToken, let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONEncoder().encode(ChatRequest(
            model: config.model.trimmingCharacters(in: .whitespacesAndNewlines),
            messages: [.init(role: "system", content: instructions), .init(role: "user", content: text)],
            temperature: 0.3,
            stream: false
        ))
        return request
    }

    static func parse(data: Data, status: Int) throws -> String {
        switch status {
        case 200..<300: break
        case 401, 403: throw CXWritingError.unauthorized
        default: throw CXWritingError.endpointRejected(status)
        }
        guard let content = (try? JSONDecoder().decode(ChatResponse.self, from: data))?.choices.first?.message.content
        else { throw CXWritingError.emptyResponse }
        return content
    }

    private final class RefuseRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    /// Ephemeral session: no cookies, cache, or credential storage on disk.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 45
        configuration.waitsForConnectivity = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        return URLSession(configuration: configuration, delegate: RefuseRedirects(), delegateQueue: nil)
    }()

    private static func runEndpoint(instructions: String, text: String, config: CXWritingProviderConfig) async throws -> String {
        let token = config.usesToken ? CXWritingKeychain.token(for: config.completionsURL) : nil
        if config.usesToken && token == nil { throw CXWritingError.unauthorized }
        let request = try makeRequest(instructions: instructions, text: text, config: config, token: token)
        do {
            let (data, response) = try await session.data(for: request)
            return try parse(data: data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch let error as CXWritingError {
            throw error
        } catch let error as URLError where error.code == .timedOut {
            throw CXWritingError.timedOut
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw CXWritingError.network
        }
    }

    // MARK: Typed translation

    /// Apple's Translation framework on iOS 26 (on-device, language pack required), then the
    /// writing model as a fallback. `source` nil detects the language from the text.
    @MainActor
    static func translate(
        _ text: String,
        from source: String? = nil,
        to target: String,
        config: CXWritingProviderConfig,
        fullAccess: Bool
    ) async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw CXWritingError.emptyText }
        let targetLanguage = Locale.Language(identifier: target)
        if #available(iOS 26.0, *),
           let sourceLanguage = source.map({ Locale.Language(identifier: $0) }) ?? DictationTranslator.detectedLanguage(of: trimmed) {
            if sourceLanguage.languageCode == targetLanguage.languageCode { return trimmed }
            let engine = TranslationEngine.apple
            if await engine.status(sourceLanguage, targetLanguage) == .installed,
               let translated = try? await engine.translate(trimmed, sourceLanguage, targetLanguage),
               !translated.isEmpty {
                return translated
            }
        }
        let english = Locale(identifier: "en")
        let name = english.localizedString(forIdentifier: target) ?? target
        let sourceName = source.map { english.localizedString(forIdentifier: $0) ?? $0 }
        do {
            return try await run(
                instructions: CXWritingPrompt.translateInstructions(to: name, from: sourceName),
                text: trimmed, config: config, fullAccess: fullAccess
            )
        } catch CXWritingError.noEngine {
            throw CXWritingError.translationUnavailable
        }
    }
}
