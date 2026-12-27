import Foundation

/// A single coordinated file keeps the request and its result in one transaction.
public final class VoiceTransferStore {
  public static let resultNotification = "app.myime.ios.voice-result"
  public static let route = HamsterConstants.appURL + "/voice"

  private struct Request: Codable {
    let id: UUID
    let created: Date
  }

  private struct Result: Codable {
    let id: UUID
    let completed: Date
    let text: String
  }

  private struct Transfer: Codable {
    let request: Request
    var result: Result?
  }

  private enum StoreError: Error { case unavailable }
  private static let lock = NSLock()
  private let directory: URL?
  private let now: () -> Date

  public convenience init() {
    let container = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: HamsterConstants.appGroupName
    )
    self.init(directory: container?.appendingPathComponent("Voice", isDirectory: true))
  }

  public init(directory: URL?, now: @escaping () -> Date = Date.init) {
    self.directory = directory
    self.now = now
  }

  @discardableResult
  public func begin() throws -> UUID {
    try coordinate(create: true) { file in
      let request = Request(id: UUID(), created: now())
      try write(Transfer(request: request, result: nil), to: file)
      return request.id
    }
  }

  public func pendingRequest() throws -> UUID? {
    try coordinate { file in
      guard let transfer = try readFresh(file), transfer.result == nil else { return nil }
      return transfer.request.id
    }
  }

  public struct Opening: Equatable {
    public let request: UUID?
    /// The microphone may only be used without a tap when the keyboard asked for it.
    public var record: Bool { request != nil }
    public let standby: Bool
  }

  /// Any web page or app can open the voice links, so a link alone proves nothing.
  /// The keyboard leaves a request in the shared container before it opens one.
  public func opening(fromLink: Bool, standby: Bool) -> Opening {
    let request = fromLink ? (try? pendingRequest()) : nil
    return Opening(request: request, standby: standby && request != nil)
  }

  @discardableResult
  public func publish(_ text: String, for id: UUID) throws -> Bool {
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
    let posted = try coordinate { file in
      guard var transfer = try readFresh(file), transfer.request.id == id, transfer.result == nil else {
        return false
      }
      transfer.result = Result(id: id, completed: now(), text: text)
      try write(transfer, to: file)
      return true
    }
    if posted { DarwinNotification.post(Self.resultNotification) }
    return posted
  }

  public func takeResult() throws -> String? {
    try coordinate { file in
      guard let transfer = try readFresh(file), let result = transfer.result else { return nil }
      try FileManager.default.removeItem(at: file)
      return result.id == transfer.request.id ? result.text : nil
    }
  }

  public func cancel(_ id: UUID) throws {
    try coordinate { file in
      guard let transfer = try readFresh(file), transfer.request.id == id else { return }
      try FileManager.default.removeItem(at: file)
    }
  }

  private func readFresh(_ file: URL) throws -> Transfer? {
    guard let transfer = try read(Transfer.self, at: file) else { return nil }
    let date = transfer.result?.completed ?? transfer.request.created
    let age = now().timeIntervalSince(date)
    guard age >= 0, age < 120 else {
      try FileManager.default.removeItem(at: file)
      return nil
    }
    return transfer
  }

  func read<Value: Decodable>(_ type: Value.Type, at file: URL) throws -> Value? {
    let data: Data
    do {
      data = try Data(contentsOf: file)
    } catch let error as NSError where error.domain == NSCocoaErrorDomain &&
        (error.code == NSFileReadNoSuchFileError || error.code == NSFileNoSuchFileError) {
      return nil
    }
    guard let value = try? JSONDecoder().decode(type, from: data) else {
      try FileManager.default.removeItem(at: file)
      return nil
    }
    return value
  }

  func write<Value: Encodable>(_ transfer: Value, to file: URL) throws {
    try JSONEncoder().encode(transfer).write(to: file, options: [
      .atomic, .completeFileProtectionUntilFirstUserAuthentication
    ])
  }

  func coordinate<Value>(
    name: String = "transfer.json", create: Bool = false, _ operation: (URL) throws -> Value
  ) throws -> Value {
    guard let directory else { throw StoreError.unavailable }
    Self.lock.lock()
    defer { Self.lock.unlock() }

    var error: NSError?
    var result: Swift.Result<Value, Error>?
    let coordinator = NSFileCoordinator(filePresenter: nil)
    coordinator.coordinate(writingItemAt: directory, options: [], error: &error) { url in
      result = Swift.Result {
        if create {
          try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [
            .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
          ])
          var excluded = URLResourceValues()
          excluded.isExcludedFromBackup = true
          var mutableURL = url
          try mutableURL.setResourceValues(excluded)
        }
        return try operation(url.appendingPathComponent(name))
      }
    }
    if let error { throw error }
    guard let result else { throw StoreError.unavailable }
    return try result.get()
  }
}
