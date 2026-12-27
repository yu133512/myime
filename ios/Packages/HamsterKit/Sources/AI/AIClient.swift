import Foundation

protocol AITransport: Sendable {
  func send(_ request: URLRequest) async throws -> (status: Int, data: Data)
}

final class AIRejectRedirects: NSObject, URLSessionTaskDelegate {
  static func destination(for proposed: URLRequest) -> URLRequest? { nil }

  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    completionHandler(Self.destination(for: request))
  }
}

struct AISessionTransport: AITransport {
  func send(_ request: URLRequest) async throws -> (status: Int, data: Data) {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.urlCache = nil
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    configuration.httpCookieStorage = nil
    configuration.httpShouldSetCookies = false
    configuration.urlCredentialStorage = nil
    configuration.timeoutIntervalForRequest = 45
    configuration.timeoutIntervalForResource = 45
    configuration.waitsForConnectivity = false

    let session = URLSession(configuration: configuration)
    defer { session.invalidateAndCancel() }
    let (bytes, response) = try await session.bytes(for: request, delegate: AIRejectRedirects())
    guard let http = response as? HTTPURLResponse else { throw AIError.invalidResponse }
    try AIError.checkHTTP(http.statusCode)
    guard response.expectedContentLength <= Int64(AIWire.responseLimit) else { throw AIError.responseTooLarge }

    var data = Data()
    for try await byte in bytes {
      guard data.count < AIWire.responseLimit else { throw AIError.responseTooLarge }
      data.append(byte)
    }
    return (http.statusCode, data)
  }
}

@MainActor
public final class AIClient {
  public static let shared = AIClient(store: AISettingsStore(), transport: AISessionTransport())
  public static let connectionTestText = "你好！"

  private let store: AISettingsStore
  private let transport: any AITransport
  private var isRunning = false
  /// The service and model that turned down a request to skip thinking, so that later requests need one try.
  private var rejectsSkipping: String?

  init(store: AISettingsStore, transport: any AITransport) {
    self.store = store
    self.transport = transport
  }

  /// `skipsThinking` asks a reasoning model to answer at once. A service that refuses gets the plain request.
  public func perform(_ action: AIAction, text: String, skipsThinking: Bool = false) async throws -> [String] {
    try Task.checkCancellation()
    try AIWire.validate(text)
    guard !isRunning else { throw AIError.busy }
    isRunning = true
    defer { isRunning = false }

    let credentials = try store.credentials()
    let service = credentials.endpoint.url.absoluteString + "\n" + credentials.model
    guard skipsThinking, rejectsSkipping != service else {
      return try await ask(credentials, action, text, skipsThinking: false)
    }
    do {
      return try await ask(credentials, action, text, skipsThinking: true)
    } catch AIError.requestRejected {
      let result = try await ask(credentials, action, text, skipsThinking: false)
      rejectsSkipping = service
      return result
    }
  }

  private func ask(
    _ credentials: (endpoint: AIEndpoint, model: String, key: String), _ action: AIAction, _ text: String,
    skipsThinking: Bool
  ) async throws -> [String] {
    let body = try AIWire.body(model: credentials.model, action: action, text: text, skipsThinking: skipsThinking)
    let response = try await send(to: credentials.endpoint.url, key: credentials.key, body: body)
    return try AIWire.result(action: action, status: response.status, data: response.data)
  }

  /// Lists the models for settings that may not be saved yet. Sends the key and no text.
  public func models(address: String, key: String) async throws -> [String] {
    try Task.checkCancellation()
    guard !isRunning else { throw AIError.busy }
    isRunning = true
    defer { isRunning = false }

    let credentials = try store.enteredCredentials(address: address, key: key)
    do {
      let response = try await send(to: credentials.endpoint.modelsURL, key: credentials.key, body: nil)
      return try AIWire.models(status: response.status, data: response.data)
    } catch AIError.notFound, AIError.requestRejected, AIError.invalidResponse {
      throw AIError.modelsUnavailable
    }
  }

  /// Posts the body, or gets the URL when there is none.
  private func send(to url: URL, key: String, body: Data?) async throws -> (status: Int, data: Data) {
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 45)
    request.httpMethod = body == nil ? "GET" : "POST"
    request.httpShouldHandleCookies = false
    if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
    request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
    request.httpBody = body

    do {
      try Task.checkCancellation()
      let response = try await transport.send(request)
      try Task.checkCancellation()
      return response
    } catch {
      if Task.isCancelled || error is CancellationError { throw CancellationError() }
      if let error = error as? URLError {
        if error.code == .cancelled { throw CancellationError() }
        throw AIError.connectionError(error)
      }
      if let error = error as? AIError { throw error }
      throw AIError.connection
    }
  }
}
