import Darwin
import Foundation

public enum AIAction: String, CaseIterable, Codable, Sendable {
  case polish, correct, translate, reply
  case dictation

  /// The actions offered as buttons. Dictation only runs after voice input.
  public static let allCases: [AIAction] = [.polish, .correct, .translate, .reply]

  public var title: String {
    switch self {
    case .polish: return "润色"
    case .correct: return "纠错"
    case .translate: return "翻译"
    case .reply: return "回复"
    case .dictation: return "语音整理"
    }
  }
}

public enum AIError: Error, Equatable, Sendable {
  case notConfigured, invalidAddress, invalidKey, notFound, requestRejected, rateLimited, server
  case timeout, offline, connection, invalidResponse, emptyResult, truncated
  case inputTooLong, responseTooLarge, redirect, busy, settingsUnavailable, invalidConfig
  case keyMissing, modelsUnavailable
  case keychain(Int32)

  public var message: String {
    switch self {
    case .notConfigured: return "请在 MyIME App 的「AI 助手」中配置 API 地址、Key 和模型名。"
    case .invalidAddress: return "请输入有效的 API 地址。公网地址须使用 HTTPS，本机或局域网地址可使用 HTTP。"
    case .invalidKey: return "Key 无效或没有访问权限，请在 App 中检查。"
    case .notFound: return "接口地址或模型不存在，请在 App 中检查。"
    case .requestRejected: return "服务拒绝了请求，请检查模型名和 API 地址"
    case .rateLimited: return "已达到服务额度或请求频率限制，请检查服务账户。"
    case .server: return "AI 服务出错，请稍后重试。"
    case .timeout: return "请求超时，请重试。"
    case .offline: return "当前网络不可用，请检查网络连接。"
    case .connection: return "无法连接到 AI 服务，请检查地址、证书和网络权限。"
    case .invalidResponse: return "AI 返回的格式不符合要求，请重试。"
    case .emptyResult: return "AI 没有返回可用内容，请重试。"
    case .truncated: return "AI 返回的结果被截断，请缩短原文后重试。"
    case .inputTooLong: return "原文超过 6000 字符，请缩短选区或文字后重试。"
    case .responseTooLarge: return "AI 返回内容超过 1 MB，请缩短原文后重试。"
    case .redirect: return "接口要求重定向，请在 App 中填写最终的 API 地址。"
    case .busy: return "已有 AI 请求正在进行，请等待完成或取消。"
    case .settingsUnavailable: return "AI 设置无法读取或保存，请在 App 中检查后重试。"
    case .invalidConfig: return "无法识别这个文件。请选择 MyIME 导出的 AI 配置文件，并确认双方都是最新版本。"
    case .keyMissing: return "请先填写 API Key，再获取模型。"
    case .modelsUnavailable: return "没有获取到模型列表。请检查 API 地址，一般以 /v1 结尾。服务商不提供列表时，请手动填写模型名。"
    case .keychain(let status): return "无法访问 AI 钥匙串（错误码 \(status)）。"
    }
  }

  static func checkHTTP(_ status: Int) throws {
    switch status {
    case 200..<300: return
    case 300..<400: throw AIError.redirect
    case 401, 403: throw AIError.invalidKey
    case 404: throw AIError.notFound
    case 400, 422: throw AIError.requestRejected
    case 402, 429: throw AIError.rateLimited
    case 500..<600: throw AIError.server
    default: throw AIError.invalidResponse
    }
  }

  static func connectionError(_ error: URLError) -> AIError {
    switch error.code {
    case .timedOut: return .timeout
    case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed: return .offline
    case .httpTooManyRedirects, .redirectToNonExistentLocation: return .redirect
    case .badServerResponse, .cannotDecodeContentData, .cannotDecodeRawData, .cannotParseResponse:
      return .invalidResponse
    default: return .connection
    }
  }
}

struct AIEndpoint {
  let base: URL
  let url: URL
  let modelsURL: URL
  let host: String

  init(_ address: String) throws {
    let value = address.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.contains("\\"), !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
          var parts = URLComponents(string: value),
          let scheme = parts.scheme?.lowercased(), scheme == "https" || scheme == "http",
          let rawHost = parts.url?.host?.lowercased(), !rawHost.isEmpty,
          !rawHost.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
          parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
          parts.port.map({ (1...65535).contains($0) }) ?? true
    else { throw AIError.invalidAddress }

    var host = rawHost
    if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
    if host.hasSuffix(".") { host.removeLast() }
    guard !host.isEmpty, scheme == "https" || Self.isLocal(host) else { throw AIError.invalidAddress }

    parts.scheme = scheme
    var path = parts.percentEncodedPath
    while path.hasSuffix("/") { path.removeLast() }
    let suffix = "/chat/completions"
    if path.hasSuffix(suffix) { path.removeLast(suffix.count) }
    while path.hasSuffix("/") { path.removeLast() }
    parts.percentEncodedPath = path
    guard let base = parts.url else { throw AIError.invalidAddress }
    parts.percentEncodedPath = path + suffix
    guard let url = parts.url else { throw AIError.invalidAddress }
    parts.percentEncodedPath = path + "/models"
    guard let modelsURL = parts.url else { throw AIError.invalidAddress }

    self.base = base
    self.url = url
    self.modelsURL = modelsURL
    self.host = host
  }

  private static func isLocal(_ host: String) -> Bool {
    if host == "localhost" { return true }
    if host.hasSuffix(".local") {
      return host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
        !label.isEmpty && label.utf8.allSatisfy {
          (97...122).contains($0) || (48...57).contains($0) || $0 == 45
        }
      }
    }
    var v4 = in_addr()
    if inet_pton(AF_INET, host, &v4) == 1 {
      let ip = UInt32(bigEndian: v4.s_addr)
      return ip >> 24 == 127 || ip >> 24 == 10 || ip >> 20 == 0xAC1
        || ip >> 16 == 0xC0A8 || ip >> 16 == 0xA9FE
    }
    var v6 = in6_addr()
    let address = String(host.prefix { $0 != "%" })
    guard inet_pton(AF_INET6, address, &v6) == 1 else { return false }
    return withUnsafeBytes(of: &v6) { bytes in
      (bytes.dropLast().allSatisfy { $0 == 0 } && bytes[15] == 1)
        || bytes[0] & 0xFE == 0xFC || (bytes[0] == 0xFE && bytes[1] & 0xC0 == 0x80)
    }
  }
}

enum AIWire {
  static let inputLimit = 6000
  static let responseLimit = 1_048_576
  private static let modelLimit = 200

  struct Request: Codable, Equatable {
    struct Message: Codable, Equatable {
      let role: String
      let content: String
    }
    struct Thinking: Codable, Equatable {
      let type: String
    }
    let model: String
    let messages: [Message]
    var thinking: Thinking?
  }

  private struct Prompts: Decodable {
    let version: Int
    let actions: [String: String]
  }

  private struct Response: Decodable {
    struct Choice: Decodable {
      struct Message: Decodable { let content: String? }
      let message: Message?
      let finish_reason: String?
    }
    let choices: [Choice]
  }

  private struct Models: Decodable {
    struct Model: Decodable { let id: String }
    let data: [Model]
  }

  static func bundledJSON(_ name: String) throws -> Data {
    guard let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "AIPrompts")
    else { throw AIError.invalidResponse }
    do { return try Data(contentsOf: url) }
    catch { throw AIError.invalidResponse }
  }

  static func validate(_ text: String) throws {
    guard text.count <= inputLimit else { throw AIError.inputTooLong }
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AIError.emptyResult }
  }

  /// Only `skipsThinking` adds a field that not every service knows.
  static func body(model: String, action: AIAction, text: String, skipsThinking: Bool = false) throws -> Data {
    try validate(text)
    let prompts = try? JSONDecoder().decode(Prompts.self, from: bundledJSON("prompts"))
    guard let prompts, prompts.version == 1, let prompt = prompts.actions[action.rawValue]
    else { throw AIError.invalidResponse }
    var index = 0
    var start = "<<<MYIME_TEXT>>>"
    var end = "<<<END_MYIME_TEXT>>>"
    while text.contains(start) || text.contains(end) {
      index += 1
      start = "<<<MYIME_TEXT_\(index)>>>"
      end = "<<<END_MYIME_TEXT_\(index)>>>"
    }
    let request = Request(model: model, messages: [
      .init(role: "system", content: prompt.replacingOccurrences(of: "{start}", with: start)
        .replacingOccurrences(of: "{end}", with: end)),
      .init(role: "user", content: start + "\n" + text + "\n" + end),
    ], thinking: skipsThinking ? .init(type: "disabled") : nil)
    return try JSONEncoder().encode(request)
  }

  /// The model names from the service, which are shown to the user and saved, so odd ones are dropped.
  static func models(status: Int, data: Data) throws -> [String] {
    try AIError.checkHTTP(status)
    guard data.count <= responseLimit else { throw AIError.responseTooLarge }
    guard let response = try? JSONDecoder().decode(Models.self, from: data) else { throw AIError.invalidResponse }
    let names = response.data.map { $0.id.trimmingCharacters(in: .whitespacesAndNewlines) }.filter(isModelName)
    guard !names.isEmpty else { throw AIError.modelsUnavailable }
    return Set(names).sorted { ($0.lowercased(), $0) < ($1.lowercased(), $1) }
  }

  static func isModelName(_ name: String) -> Bool {
    !name.isEmpty && name.utf16.count <= modelLimit
      && !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
  }

  static func result(action: AIAction, status: Int, data: Data) throws -> [String] {
    try AIError.checkHTTP(status)
    guard data.count <= responseLimit else { throw AIError.responseTooLarge }
    guard let response = try? JSONDecoder().decode(Response.self, from: data)
    else { throw AIError.invalidResponse }
    guard let choice = response.choices.first else { throw AIError.emptyResult }
    if choice.finish_reason == "length" { throw AIError.truncated }
    guard let content = choice.message?.content else { throw AIError.emptyResult }
    let text = clean(content)
    guard !text.isEmpty else { throw AIError.emptyResult }
    guard action == .reply else { return [text] }

    guard let strings = try? JSONDecoder().decode([String].self, from: Data(text.utf8))
    else { throw AIError.invalidResponse }
    guard !strings.isEmpty else { throw AIError.emptyResult }
    guard strings.count == 3 else { throw AIError.invalidResponse }
    let replies = strings.map(clean)
    guard replies.allSatisfy({ !$0.isEmpty }) else { throw AIError.emptyResult }
    return replies
  }

  private static func clean(_ content: String) -> String {
    let text = content.replacingOccurrences(
      of: #"(?is)<think\b[^>]*>.*?(?:</think\s*>|\z)"#, with: "", options: .regularExpression
    ).trimmingCharacters(in: .whitespacesAndNewlines)
    let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
    if lines.count >= 2, lines.first?.hasPrefix("\u{60}\u{60}\u{60}") == true,
       lines.last == "\u{60}\u{60}\u{60}" {
      return lines.dropFirst().dropLast().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return text
  }
}
