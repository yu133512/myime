import Foundation
import Security
import XCTest
@testable import HamsterKit

final class AITests: XCTestCase {
  func testSharedRequestsAndResponses() throws {
    let fixture = try XCTUnwrap(JSONSerialization.jsonObject(with: AIWire.bundledJSON("cases")) as? [String: Any])
    let model = try XCTUnwrap(fixture["model"] as? String)
    let cases = try XCTUnwrap(fixture["cases"] as? [[String: Any]])
    XCTAssertGreaterThanOrEqual(cases.count, 8)
    let errors: [String: AIError] = [
      "invalidResponse": .invalidResponse, "emptyResult": .emptyResult,
      "rateLimited": .rateLimited, "requestRejected": .requestRejected, "truncated": .truncated,
    ]

    for entry in cases {
      let name = try XCTUnwrap(entry["name"] as? String)
      let action = try XCTUnwrap(AIAction(rawValue: XCTUnwrap(entry["action"] as? String)))
      let text = try XCTUnwrap(entry["input"] as? String)
      let status = try XCTUnwrap(entry["status"] as? Int)
      let body = try AIWire.body(model: model, action: action, text: text)
      let actual = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? NSDictionary)
      let expected = try XCTUnwrap(entry["request"] as? NSDictionary)
      XCTAssertEqual(actual, expected, name)

      let response = try JSONSerialization.data(withJSONObject: XCTUnwrap(entry["response"]))
      if let result = entry["result"] as? [String] {
        XCTAssertEqual(try AIWire.result(action: action, status: status, data: response), result, name)
      } else {
        let errorName = try XCTUnwrap(entry["error"] as? String)
        let expectedError = try XCTUnwrap(errors[errorName])
        XCTAssertThrowsError(try AIWire.result(action: action, status: status, data: response), name) {
          XCTAssertEqual($0 as? AIError, expectedError)
        }
      }
    }
  }

  func testDictationHasItsOwnPromptAndIsNotOfferedAsAButton() throws {
    XCTAssertEqual(AIAction.allCases, [.polish, .correct, .translate, .reply])
    let body = try AIWire.body(model: "model", action: .dictation, text: "你好吗")
    let request = try JSONDecoder().decode(AIWire.Request.self, from: body)
    let system = try XCTUnwrap(request.messages.first?.content)
    XCTAssertTrue(system.contains("语音识别") && system.contains("标点"))
    XCTAssertFalse(system.contains("{start}"))
    XCTAssertEqual(request.messages.last?.content, "<<<MYIME_TEXT>>>\n你好吗\n<<<END_MYIME_TEXT>>>")
  }

  func testEndpointNormalizationAndLocalHTTPOnly() throws {
    let expected = "https://example.invalid/v1/chat/completions"
    XCTAssertEqual(try AIEndpoint(" https://example.invalid/v1/// \n").url.absoluteString, expected)
    XCTAssertEqual(try AIEndpoint(expected + "/").url.absoluteString, expected)
    XCTAssertEqual(try AIEndpoint(expected).base.absoluteString, "https://example.invalid/v1")
    XCTAssertEqual(try AIEndpoint("https://example.invalid").url.path, "/chat/completions")
    XCTAssertEqual(try AIEndpoint("https://EXAMPLE.invalid.").host, "example.invalid")

    for host in ["localhost", "127.0.0.1", "10.2.3.4", "172.16.0.1", "172.31.0.1",
                 "192.168.2.3", "169.254.2.3", "model.local", "[::1]", "[fd00::1]", "[fe80::1]"] {
      XCTAssertNoThrow(try AIEndpoint("http://\(host):8000/v1"))
    }
    for address in ["http://example.invalid", "http://8.8.8.8", "http://localhost.example.invalid",
                    "http://172.32.0.1", "http://172.15.0.1", "http://127.1", "http://0x7f000001",
                    "http://127.0.0.1%00.example.invalid", "http://[2001:4860::1]", "http://[::]",
                    "file:///example", "https:///v1", "https://example.invalid:99999",
                    "https://example.invalid/v1?token=fixture", "https://example.invalid/#private",
                    "https://user:password@example.invalid", "https://example.invalid\\@else.invalid"] {
      XCTAssertThrowsError(try AIEndpoint(address)) { XCTAssertEqual($0 as? AIError, .invalidAddress) }
    }
  }

  func testModelListDropsDuplicatesAndUnusableNames() throws {
    func models(_ json: String, status: Int = 200) throws -> [String] {
      try AIWire.models(status: status, data: Data(json.utf8))
    }
    let long = String(repeating: "x", count: 201)
    XCTAssertEqual(try models(#"{"object":"list","data":[{"id":"b","owned_by":"x"},{"id":" A/1 "},{"id":"b"},"# +
      #"{"id":" "},{"id":"a\nb"},{"id":""# + long + #""}]}"#), ["A/1", "b"])
    XCTAssertThrowsError(try models(#"{"data":[]}"#)) { XCTAssertEqual($0 as? AIError, .modelsUnavailable) }
    for invalid in ["", "<html>", "[]", "{}", #"{"data":[{"name":"a"}]}"#] {
      XCTAssertThrowsError(try models(invalid)) { XCTAssertEqual($0 as? AIError, .invalidResponse) }
    }
    XCTAssertThrowsError(try models("", status: 401)) { XCTAssertEqual($0 as? AIError, .invalidKey) }
    XCTAssertEqual(try AIEndpoint("https://example.invalid/v1/chat/completions").modelsURL.absoluteString,
                   "https://example.invalid/v1/models")
  }

  func testRedirectDelegateRefusesOtherHostsAndDowngrades() throws {
    let delegate = AIRejectRedirects()
    let session = URLSession(configuration: .ephemeral)
    defer { session.invalidateAndCancel() }
    let original = try XCTUnwrap(URL(string: "https://example.invalid/v1/chat/completions"))
    let response = try XCTUnwrap(HTTPURLResponse(url: original, statusCode: 307, httpVersion: nil, headerFields: nil))
    let task = session.dataTask(with: original)
    for address in ["https://else.invalid/v1", "http://example.invalid/v1", "https://example.invalid/v2"] {
      var request = try URLRequest(url: XCTUnwrap(URL(string: address)))
      request.setValue("Bearer fixture", forHTTPHeaderField: "Authorization")
      let called = expectation(description: "Redirect callback invoked")
      delegate.urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: request) { next in
        XCTAssertNil(next)
        called.fulfill()
      }
      wait(for: [called], timeout: 1)
    }
  }

  func testResponseAndNetworkErrorMapping() {
    let failures: [(Int, AIError)] = [
      (302, .redirect), (401, .invalidKey), (403, .invalidKey), (404, .notFound),
      (400, .requestRejected), (422, .requestRejected), (402, .rateLimited), (429, .rateLimited),
      (500, .server), (503, .server),
      (200, .invalidResponse),
    ]
    let response = Data("ignored server response".utf8)
    for (status, error) in failures {
      XCTAssertThrowsError(try AIWire.result(action: .polish, status: status, data: response)) {
        XCTAssertEqual($0 as? AIError, error)
      }
    }
    XCTAssertEqual(AIError.connectionError(URLError(.timedOut)), .timeout)
    XCTAssertEqual(AIError.connectionError(URLError(.notConnectedToInternet)), .offline)
    XCTAssertEqual(AIError.connectionError(URLError(.cannotDecodeRawData)), .invalidResponse)
    XCTAssertEqual(AIError.connectionError(URLError(.cannotConnectToHost)), .connection)
    let oversized = Data(repeating: 0, count: AIWire.responseLimit + 1)
    XCTAssertThrowsError(try AIWire.result(action: .polish, status: 200, data: oversized)) {
      XCTAssertEqual($0 as? AIError, .responseTooLarge)
    }
  }

  func testSettingsExcludeBackupAndHostChangesClearKey() throws {
    let directory = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let keychain = FakeAIKeychain()
    let store = AISettingsStore(directory: directory, keychain: keychain)
    XCTAssertNil(try store.status().settings)
    XCTAssertFalse(try store.save(.init(address: "https://one.invalid/v1/", model: " model "), key: "secret-one"))
    XCTAssertEqual(keychain.readHosts, ["one.invalid"])
    XCTAssertTrue(try store.status().hasKey)
    XCTAssertEqual(try store.status().settings, .init(address: "https://one.invalid/v1", model: "model"))
    let settings = directory.appendingPathComponent("settings.json")
    for url in [directory, settings] {
      XCTAssertEqual(try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }
    let data = try Data(contentsOf: settings)
    let serialized = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: String])
    XCTAssertEqual(Set(serialized.keys), ["address", "model"])
    XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("secret-one"))

    XCTAssertFalse(try store.save(.init(address: "https://ONE.invalid/v2", model: "model"), key: ""))
    XCTAssertTrue(try store.status().hasKey)
    XCTAssertTrue(try store.save(.init(address: "https://two.invalid/v1", model: "model"), key: "old-draft"))
    XCTAssertNil(keychain.keys["one.invalid"])
    XCTAssertNil(keychain.keys["two.invalid"])
    XCTAssertFalse(try store.status().hasKey)
    XCTAssertFalse(try store.save(.init(address: "https://two.invalid/v1", model: "model"), key: "secret-two"))
    XCTAssertTrue(try store.status().hasKey)
    try store.deleteKey()
    XCTAssertFalse(try store.status().hasKey)
  }

  func testSharingIncludesTheKeyOnlyOnRequestAndImportingReplacesIt() throws {
    let directory = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let keychain = FakeAIKeychain()
    let store = AISettingsStore(directory: directory, keychain: keychain)
    let one = AISettings(address: "https://one.invalid/v1", model: "model-a")
    let two = AISettings(address: "https://two.invalid/v1", model: "model-b")
    XCTAssertThrowsError(try store.export(includeKey: false)) { XCTAssertEqual($0 as? AIError, .notConfigured) }
    try store.save(one, key: "")
    XCTAssertThrowsError(try store.export(includeKey: true)) { XCTAssertEqual($0 as? AIError, .notConfigured) }
    try store.save(one, key: "secret-one")
    XCTAssertEqual(try store.export(includeKey: false), AIConfigFile(settings: one, key: nil))
    XCTAssertEqual(try store.export(includeKey: true), AIConfigFile(settings: one, key: "secret-one"))

    XCTAssertFalse(try store.importConfig(AIConfigFile(settings: two, key: "secret-two")))
    XCTAssertEqual(keychain.keys, ["two.invalid": "secret-two"])
    XCTAssertEqual(try store.status().settings, two)
    XCTAssertFalse(try store.importConfig(AIConfigFile(settings: .init(address: two.address, model: "c"), key: nil)))
    XCTAssertEqual(keychain.keys, ["two.invalid": "secret-two"])
    XCTAssertTrue(try store.importConfig(AIConfigFile(settings: one, key: nil)))
    XCTAssertTrue(keychain.keys.isEmpty)
  }

  func testKeychainErrorsAndFailedReadbackAreReported() throws {
    let directory = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let keychain = FakeAIKeychain()
    let store = AISettingsStore(directory: directory, keychain: keychain)
    let settings = AISettings(address: "https://example.invalid", model: "model")
    keychain.readOverride = "corrupt"
    XCTAssertThrowsError(try store.save(settings, key: "secret")) {
      XCTAssertEqual($0 as? AIError, .keychain(errSecDecode))
    }
    XCTAssertTrue(keychain.keys.isEmpty)
    keychain.readOverride = nil
    keychain.error = .keychain(errSecMissingEntitlement)
    XCTAssertThrowsError(try store.save(settings, key: "secret")) {
      XCTAssertEqual($0 as? AIError, .keychain(errSecMissingEntitlement))
    }
    XCTAssertFalse(try String(contentsOf: directory.appendingPathComponent("settings.json"), encoding: .utf8)
      .contains("secret"))
  }

  @MainActor
  func testUnconfiguredAndOversizedInputDoNotSendAndFailuresDoNotRetry() async throws {
    let directory = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = AISettingsStore(directory: directory, keychain: FakeAIKeychain())
    let transport = FakeAITransport(error: URLError(.networkConnectionLost))
    let client = AIClient(store: store, transport: transport)

    do {
      _ = try await client.perform(.correct, text: "text")
      XCTFail("Expected missing configuration")
    } catch { XCTAssertEqual(error as? AIError, .notConfigured) }

    try store.save(.init(address: "https://example.invalid/v1/", model: "model"), key: "fixture")
    do {
      _ = try await client.perform(.polish, text: String(repeating: "👨‍👩‍👧", count: 6001))
      XCTFail("Expected input size rejection")
    } catch { XCTAssertEqual(error as? AIError, .inputTooLong) }
    let before = await transport.requests
    XCTAssertTrue(before.isEmpty)

    do {
      _ = try await client.perform(.translate, text: "  text  ")
      XCTFail("Expected network failure")
    } catch { XCTAssertEqual(error as? AIError, .offline) }
    let requests = await transport.requests
    XCTAssertEqual(requests.count, 1)
    let request = try XCTUnwrap(requests.first)
    XCTAssertEqual(request.httpMethod, "POST")
    XCTAssertEqual(request.url?.path, "/v1/chat/completions")
    XCTAssertEqual(request.timeoutInterval, 45)
    XCTAssertFalse(request.httpShouldHandleCookies)
    XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
    let body = try JSONDecoder().decode(AIWire.Request.self, from: XCTUnwrap(request.httpBody))
    XCTAssertEqual(body.messages.last?.content, "<<<MYIME_TEXT>>>\n  text  \n<<<END_MYIME_TEXT>>>")
  }

  @MainActor
  func testModelsUseEnteredSettingsAndSendASavedKeyOnlyToItsOwnHost() async throws {
    let directory = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = AISettingsStore(directory: directory, keychain: FakeAIKeychain())
    let transport = FakeAITransport(reply: #"{"data":[{"id":"b"},{"id":"A"}]}"#)
    let client = AIClient(store: store, transport: transport)

    func assertFails(_ address: String, _ key: String, _ expected: AIError, line: UInt = #line) async {
      do {
        _ = try await client.models(address: address, key: key)
        XCTFail("Expected \(expected)", line: line)
      } catch { XCTAssertEqual(error as? AIError, expected, line: line) }
    }

    await assertFails("https://one.invalid/v1", "", .keyMissing)
    await assertFails("", "secret", .invalidAddress)
    await assertFails("https://one.invalid/v1", "secret 中文", .invalidKey)
    let entered = try await client.models(address: " https://one.invalid/v1/ ", key: " draft ")
    XCTAssertEqual(entered, ["A", "b"])
    XCTAssertNil(try store.status().settings)

    try store.save(.init(address: "https://one.invalid/v1", model: "model"), key: "saved")
    let saved = try await client.models(address: "https://one.invalid/v2", key: "")
    XCTAssertEqual(saved, ["A", "b"])
    await assertFails("https://two.invalid/v1", "", .keyMissing)

    let requests = await transport.requests
    XCTAssertEqual(requests.map { $0.url?.absoluteString },
                   ["https://one.invalid/v1/models", "https://one.invalid/v2/models"])
    XCTAssertEqual(requests.map { $0.value(forHTTPHeaderField: "Authorization") }, ["Bearer draft", "Bearer saved"])
    XCTAssertTrue(requests.allSatisfy { $0.httpMethod == "GET" && $0.httpBody == nil })

    let page = AIClient(store: store, transport: FakeAITransport(reply: "<html>"))
    do {
      _ = try await page.models(address: "https://one.invalid", key: "")
      XCTFail("Expected no model list")
    } catch { XCTAssertEqual(error as? AIError, .modelsUnavailable) }
  }

  @MainActor
  func testAServiceThatRefusesToSkipThinkingGetsThePlainRequestAndIsRemembered() async throws {
    let directory = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = AISettingsStore(directory: directory, keychain: FakeAIKeychain())
    try store.save(.init(address: "https://example.invalid/v1", model: "model"), key: "fixture")

    func sent(_ client: AIClient, _ transport: FakeAITransport, skips: Bool = true) async throws -> [String?] {
      let before = await transport.requests.count
      let result = try await client.perform(.dictation, text: "你号", skipsThinking: skips)
      XCTAssertEqual(result, ["result"])
      return try await transport.requests.dropFirst(before).map {
        try JSONDecoder().decode(AIWire.Request.self, from: XCTUnwrap($0.httpBody)).thinking?.type
      }
    }

    let willing = FakeAITransport()
    let client = AIClient(store: store, transport: willing)
    let plain = try await sent(client, willing, skips: false)
    XCTAssertEqual(plain, [nil])
    let fast = try await sent(client, willing)
    XCTAssertEqual(fast, ["disabled"])

    let refusing = FakeAITransport(refusesSkipping: 400)
    let other = AIClient(store: store, transport: refusing)
    let first = try await sent(other, refusing)
    XCTAssertEqual(first, ["disabled", nil])
    let second = try await sent(other, refusing)
    XCTAssertEqual(second, [nil])
    try store.save(.init(address: "https://example.invalid/v1", model: "other"), key: "")
    let changed = try await sent(other, refusing)
    XCTAssertEqual(changed, ["disabled", nil])

    // Other problems are not retried.
    let limited = FakeAITransport(refusesSkipping: 429)
    do {
      _ = try await AIClient(store: store, transport: limited).perform(.dictation, text: "你号", skipsThinking: true)
      XCTFail("Expected the rate limit")
    } catch { XCTAssertEqual(error as? AIError, .rateLimited) }
    let count = await limited.requests.count
    XCTAssertEqual(count, 1)
  }

  @MainActor
  func testCancellationAndSameClientSingleRequest() async throws {
    let directory = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = AISettingsStore(directory: directory, keychain: FakeAIKeychain())
    try store.save(.init(address: "https://example.invalid", model: "model"), key: "fixture")
    let transport = FakeAITransport(suspendFirstRequest: true)
    let client = AIClient(store: store, transport: transport)
    let task = Task { try await client.perform(.polish, text: "text") }
    defer { task.cancel() }
    await transport.waitUntilStarted()
    do {
      _ = try await client.perform(.correct, text: "second request")
      XCTFail("The client must reject an overlapping request")
    } catch { XCTAssertEqual(error as? AIError, .busy) }

    task.cancel()
    do {
      _ = try await task.value
      XCTFail("Expected cancellation")
    } catch { XCTAssertTrue(error is CancellationError) }

    let requestsBeforeRestart = await transport.requests
    XCTAssertEqual(requestsBeforeRestart.count, 1)
    let result = try await client.perform(.correct, text: "after cancellation")
    XCTAssertEqual(result, ["result"])
    let requestsAfterRestart = await transport.requests
    XCTAssertEqual(requestsAfterRestart.count, 2)
  }

  private func temporaryDirectory() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
  }
}

private final class FakeAIKeychain: AIKeychain {
  var keys: [String: String] = [:]
  var readHosts: [String] = []
  var readOverride: String?
  var error: AIError?

  func read(host: String) throws -> String? {
    if let error { throw error }
    readHosts.append(host)
    return readOverride ?? keys[host]
  }

  func write(_ key: String, host: String) throws {
    if let error { throw error }
    keys[host] = key
  }

  func delete(host: String) throws {
    if let error { throw error }
    keys.removeValue(forKey: host)
  }
}

private actor FakeAITransport: AITransport {
  private(set) var requests: [URLRequest] = []
  private var waiter: CheckedContinuation<Void, Never>?
  private let error: URLError?
  private let suspendFirstRequest: Bool
  private let reply: String
  private let refusesSkipping: Int?

  /// `refusesSkipping` is the status for requests that ask to skip thinking.
  init(error: URLError? = nil, suspendFirstRequest: Bool = false, refusesSkipping: Int? = nil,
       reply: String = #"{"choices":[{"message":{"content":"result"},"finish_reason":"stop"}]}"#) {
    self.error = error
    self.reply = reply
    self.refusesSkipping = refusesSkipping
    self.suspendFirstRequest = suspendFirstRequest
  }

  func waitUntilStarted() async {
    if !requests.isEmpty { return }
    await withCheckedContinuation { waiter = $0 }
  }

  func send(_ request: URLRequest) async throws -> (status: Int, data: Data) {
    requests.append(request)
    waiter?.resume()
    waiter = nil
    if suspendFirstRequest && requests.count == 1 { try await Task.sleep(nanoseconds: 5_000_000_000) }
    if let error { throw error }
    if let refusesSkipping, let body = request.httpBody, String(decoding: body, as: UTF8.self).contains("thinking") {
      return (refusesSkipping, Data())
    }
    return (200, Data(reply.utf8))
  }
}
