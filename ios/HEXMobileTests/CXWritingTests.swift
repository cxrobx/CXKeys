@testable import HEX
import XCTest

final class CXWritingTests: XCTestCase {
    private var suite: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suite = "CXWritingTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testCommandsRoundTripUnderSharedKeyAndSkipBuiltins() throws {
        let store = CXWritingStore(defaults: defaults)
        store.customCommands = [
            CXWritingCommand(id: "a", name: "Warmer", prompt: "Make it warmer."),
            CXWritingBuiltin.grammar,
        ]
        let data = try XCTUnwrap(defaults.data(forKey: "cx.commands"))
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        XCTAssertEqual(raw.count, 1)
        XCTAssertEqual(Set(raw[0].keys), ["id", "name", "prompt", "version"])
        XCTAssertEqual(store.customCommands.map(\.name), ["Warmer"])
    }

    func testDecodeDropsBadEntriesAndKeepsGoodOnes() {
        let json = """
        [{"id":"1","name":"Ok","prompt":"Do it"},
         {"id":"2","name":"","prompt":"x"},
         {"name":"no id","prompt":"x"},
         {"id":"3","name":"Mac","prompt":"From Mac","extra":true}]
        """
        let commands = CXWritingStore.decodeCommands(Data(json.utf8))
        XCTAssertEqual(commands.map(\.id), ["1", "3"])
        XCTAssertEqual(commands[1].version, 1)
        XCTAssertTrue(CXWritingStore.decodeCommands(Data("garbage".utf8)).isEmpty)
    }

    func testMyStyleAppearsOnlyWithAStyle() {
        let store = CXWritingStore(defaults: defaults)
        XCTAssertFalse(store.allCommands.contains { $0.id == CXWritingBuiltin.myStyleID })
        store.style = "lowercase, short"
        let mine = store.allCommands.first { $0.id == CXWritingBuiltin.myStyleID }
        XCTAssertTrue(mine?.prompt.contains("lowercase, short") == true)
        XCTAssertEqual(store.allCommands.last?.id, CXWritingBuiltin.codingPrompt.id)
    }

    func testEndpointRequiresHTTPSAndNoCredentialsInURL() {
        var config = CXWritingProviderConfig(baseURL: "https://mini.example.ts.net/v1", model: "m")
        XCTAssertEqual(config.completionsURL?.absoluteString, "https://mini.example.ts.net/v1/chat/completions")
        config.baseURL = "https://mini.example.ts.net/v1/chat/completions/"
        XCTAssertEqual(config.completionsURL?.absoluteString, "https://mini.example.ts.net/v1/chat/completions")
        for bad in ["http://mini.example/v1", "https://user:pw@host/v1", "https://host/v1?key=1", "host/v1", ""] {
            config.baseURL = bad
            XCTAssertNil(config.completionsURL, bad)
        }
        XCTAssertFalse(CXWritingProviderConfig().isEndpointConfigured)
    }

    func testRouting() {
        let endpoint = CXWritingProviderConfig(engine: .automatic, baseURL: "https://h/v1", model: "m")
        XCTAssertEqual(CXWritingEngine.route(config: endpoint, onDevice: true, fullAccess: false), .success(.onDevice))
        XCTAssertEqual(CXWritingEngine.route(config: endpoint, onDevice: false, fullAccess: true), .success(.endpoint))
        XCTAssertEqual(CXWritingEngine.route(config: endpoint, onDevice: false, fullAccess: false), .failure(.needsFullAccess))
        XCTAssertEqual(CXWritingEngine.route(config: CXWritingProviderConfig(), onDevice: false, fullAccess: true), .failure(.noEngine))
        var forced = endpoint
        forced.engine = .onDevice
        XCTAssertEqual(CXWritingEngine.route(config: forced, onDevice: false, fullAccess: true), .failure(.onDeviceUnavailable))
    }

    func testRequestAttachesTokenOnlyWhenOptedIn() throws {
        var config = CXWritingProviderConfig(engine: .endpoint, baseURL: "https://h/v1", model: " m ")
        let plain = try CXWritingEngine.makeRequest(instructions: "i", text: "t", config: config, token: "secret-value")
        XCTAssertNil(plain.value(forHTTPHeaderField: "Authorization"))
        config.usesToken = true
        let authed = try CXWritingEngine.makeRequest(instructions: "i", text: "t", config: config, token: "abc")
        XCTAssertEqual(authed.value(forHTTPHeaderField: "Authorization"), "Bearer abc")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(authed.httpBody)) as? [String: Any])
        XCTAssertEqual(body["model"] as? String, "m")
        XCTAssertEqual((body["messages"] as? [[String: String]])?.map { $0["role"] }, ["system", "user"])
    }

    func testParseResponses() throws {
        let ok = #"{"choices":[{"message":{"role":"assistant","content":"Hi."}}]}"#
        XCTAssertEqual(try CXWritingEngine.parse(data: Data(ok.utf8), status: 200), "Hi.")
        XCTAssertThrowsError(try CXWritingEngine.parse(data: Data(), status: 401)) {
            XCTAssertEqual($0 as? CXWritingError, .unauthorized)
        }
        XCTAssertThrowsError(try CXWritingEngine.parse(data: Data(), status: 500)) {
            XCTAssertEqual($0 as? CXWritingError, .endpointRejected(500))
        }
        XCTAssertThrowsError(try CXWritingEngine.parse(data: Data("{}".utf8), status: 200))
    }

    func testCleanStripsWrappers() {
        XCTAssertEqual(CXWritingPrompt.clean("  \"Hello there.\"  "), "Hello there.")
        XCTAssertEqual(CXWritingPrompt.clean("```text\nfoo\nbar\n```"), "foo\nbar")
        XCTAssertEqual(CXWritingPrompt.clean("Rewritten text: Done."), "Done.")
        XCTAssertEqual(CXWritingPrompt.clean("She said \"hi\" and \"bye\""), "She said \"hi\" and \"bye\"")
    }

    func testErrorMessagesNeverEchoSecretsOrHosts() {
        let all: [CXWritingError] = [.emptyText, .noEngine, .needsFullAccess, .onDeviceUnavailable,
                                     .endpointRejected(502), .unauthorized, .network, .timedOut,
                                     .emptyResponse, .translationUnavailable]
        for error in all { XCTAssertFalse(error.message.contains("http"), error.message) }
    }
}
