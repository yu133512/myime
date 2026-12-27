import Foundation

/// A single shared slot reserves the microphone for one keyboard controller.
public final class VoiceSessionStore {
  public static let commandNotification = "app.myime.ios.voice-command"
  public static let updateNotification = "app.myime.ios.voice-update"
  public static let standbyRoute = VoiceTransferStore.route + "?standby=1"
  public static let heartbeatTimeout: TimeInterval = 5

  public enum Level: Int, Codable, Sendable { case background = 1, standby = 2, foreground = 3 }
  /// A cold background launch also has to start the process and its audio session.
  public static func acknowledgementTimeout(for level: Level) -> TimeInterval {
    level == .background ? 3 : 1.5
  }

  public enum Command: String, Codable, Sendable { case start, finish }
  public enum Status: String, Codable, Sendable { case waiting, recording, finished, failed }

  public struct Failure: Codable, Equatable, Sendable {
    public let step: String
    public let code: Int
    public let message: String

    public init(_ step: String, _ code: Int, _ message: String) {
      self.step = step
      self.code = code
      self.message = message
    }
  }

  public struct Update: Codable, Sendable {
    public let sequence: Int
    public let status: Status
    public let text: String
    public let level: Double
    public let failure: Failure?

    public init(_ sequence: Int, _ status: Status, text: String = "", level: Double = 0,
                failure: Failure? = nil) {
      self.sequence = sequence
      self.status = status
      self.text = text
      self.level = level
      self.failure = failure
    }
  }

  public struct Session: Codable, Sendable {
    public let id: UUID
    public let level: Level
    public let created: Date
    public var heartbeat: Date
    public var acknowledged: Bool
    public var command: Command
    public var update: Update

    public func hasLiveKeyboard(at date: Date) -> Bool {
      let age = date.timeIntervalSince(heartbeat)
      return age >= 0 && age < VoiceSessionStore.heartbeatTimeout
    }
  }

  public struct Diagnostics: Codable, Sendable {
    public var level: Level?
    public var lastFailure: Failure?
  }

  private enum StoreError: Error { case busy }
  private let files: VoiceTransferStore
  private let now: () -> Date

  public init(files: VoiceTransferStore = VoiceTransferStore(), now: @escaping () -> Date = Date.init) {
    self.files = files
    self.now = now
  }

  public func begin(_ level: Level) throws -> UUID {
    let id = try files.coordinate(name: "session.json", create: true) { file in
      let date = now()
      if let current = try read(file), current.hasLiveKeyboard(at: date) { throw StoreError.busy }
      let session = Session(id: UUID(), level: level, created: date, heartbeat: date,
                            acknowledged: false, command: .start, update: Update(0, .waiting))
      try files.write(session, to: file)
      return session.id
    }
    DarwinNotification.post(Self.commandNotification)
    return id
  }

  public func current() throws -> Session? {
    try files.coordinate(name: "session.json") { try read($0) }
  }

  @discardableResult
  public func command(_ command: Command? = nil, for id: UUID) throws -> Bool {
    let changed = try mutate(id) { session in
      guard session.update.status == .waiting || session.update.status == .recording,
            session.hasLiveKeyboard(at: now()) else { return false }
      session.heartbeat = now()
      if command == .finish { session.command = .finish }
      return true
    }
    if changed { DarwinNotification.post(Self.commandNotification) }
    return changed
  }

  @discardableResult
  public func publish(_ update: Update, for id: UUID) throws -> Bool {
    let changed = try mutate(id) { session in
      guard session.hasLiveKeyboard(at: now()), update.sequence > session.update.sequence else { return false }
      if session.update.status == .waiting, update.status == .recording,
         now().timeIntervalSince(session.created) >= Self.acknowledgementTimeout(for: session.level) {
        return false
      }
      switch (session.update.status, update.status) {
      case (.waiting, .recording), (.waiting, .failed),
           (.recording, .recording), (.recording, .finished), (.recording, .failed):
        if update.status == .recording { session.acknowledged = true }
        session.update = update
        return true
      default:
        return false
      }
    }
    if changed { DarwinNotification.post(Self.updateNotification) }
    return changed
  }

  public func takeTerminal(for id: UUID) throws -> Update? {
    try files.coordinate(name: "session.json") { file in
      guard let session = try read(file), session.id == id, session.hasLiveKeyboard(at: now()),
            session.update.status == .finished || session.update.status == .failed else { return nil }
      try FileManager.default.removeItem(at: file)
      return session.update
    }
  }

  /// Removing the matching slot is the cancel command. Late callbacks cannot recreate it.
  public func cancel(_ id: UUID) throws {
    let removed = try files.coordinate(name: "session.json") { file in
      guard try read(file)?.id == id else { return false }
      try FileManager.default.removeItem(at: file)
      return true
    }
    if removed { DarwinNotification.post(Self.commandNotification) }
  }

  public func diagnostics() throws -> Diagnostics {
    try files.coordinate(name: "diagnostics.json") { file in
      try files.read(Diagnostics.self, at: file) ?? Diagnostics()
    }
  }

  public func record(level: Level? = nil, failure: Failure? = nil) throws {
    try files.coordinate(name: "diagnostics.json", create: true) { file in
      var diagnostics = try files.read(Diagnostics.self, at: file) ?? Diagnostics()
      if let level { diagnostics.level = level }
      if let failure { diagnostics.lastFailure = failure }
      try files.write(diagnostics, to: file)
    }
  }

  private func read(_ file: URL) throws -> Session? {
    guard let session = try files.read(Session.self, at: file) else { return nil }
    let age = now().timeIntervalSince(session.created)
    guard age >= 0 && age < 90 else {
      try FileManager.default.removeItem(at: file)
      return nil
    }
    return session
  }

  private func mutate(_ id: UUID, _ change: (inout Session) -> Bool) throws -> Bool {
    try files.coordinate(name: "session.json") { file in
      guard var session = try read(file), session.id == id, change(&session) else { return false }
      try files.write(session, to: file)
      return true
    }
  }
}
