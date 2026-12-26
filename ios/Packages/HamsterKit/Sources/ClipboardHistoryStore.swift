import Darwin
import Foundation

public struct ClipboardHistoryEntry: Codable, Equatable, Identifiable {
  public let id: UUID
  public let text: String
  public fileprivate(set) var date: Date
  public fileprivate(set) var isPinned: Bool

  public func matches(_ query: String) -> Bool {
    query.isEmpty || text.range(of: query, options: .caseInsensitive) != nil
  }

  public var preview: String {
    // Bound layout and accessibility work even when a saved string is very long.
    String(String(decoding: text.utf8.prefix(1024), as: UTF8.self).prefix(240))
  }
}

public enum ClipboardRetention: Int, CaseIterable, Codable {
  case oneDay = 1
  case sevenDays = 7
  case thirtyDays = 30
  case forever = 0
}

public struct ClipboardHistorySettings: Codable, Equatable {
  public var isEnabled = true
  public var retention = ClipboardRetention.thirtyDays
}

public struct ClipboardHistorySnapshot {
  public let settings: ClipboardHistorySettings
  public let entries: [ClipboardHistoryEntry]
}

public struct ClipboardChangeCursor: Codable, Equatable {
  public let count: Int
  public let bootTime: TimeInterval

  public init(count: Int, bootTime: TimeInterval) {
    self.count = count
    self.bootTime = bootTime
  }

  public static func currentBootTime() -> TimeInterval {
    var boot = timeval()
    var size = MemoryLayout<timeval>.size
    if sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0, boot.tv_sec > 0 {
      return TimeInterval(boot.tv_sec) + TimeInterval(boot.tv_usec) / 1_000_000
    }
    // A continuous monotonic clock includes time spent asleep.
    return Date().timeIntervalSince1970 - TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000
  }

  public func isSameChange(as previous: Self?) -> Bool {
    guard let previous else { return false }
    return count == previous.count && abs(bootTime - previous.bootTime) < 2
  }
}

public final class ClipboardHistoryStore {
  public static let settingsDidChangeNotification = "app.myime.ios.clipboard-settings-changed"
  public static let transientPasteboardType = "org.nspasteboard.TransientType"

  private struct Metadata: Codable {
    var settings = ClipboardHistorySettings()
    var cursor: ClipboardChangeCursor?
  }

  private enum StoreError: Error {
    case unavailable
  }

  // Both processes coordinate on the same directory URL, including initial creation.
  private static let processLock = NSLock()
  private let directory: URL?
  private let now: () -> Date
  private let files = FileManager.default

  public convenience init() {
    let container = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: HamsterConstants.appGroupName
    )
    self.init(directory: container?.appendingPathComponent("Clipboard", isDirectory: true))
  }

  public init(directory: URL?, now: @escaping () -> Date = { Date() }) {
    self.directory = directory
    self.now = now
  }

  public func snapshot() throws -> ClipboardHistorySnapshot {
    try transaction { directory in
      let settings = try readMetadata(in: directory).settings
      let entries = try editEntries(in: directory, settings: settings) { _, _ in }
      return ClipboardHistorySnapshot(
        settings: settings,
        entries: entries.filter(\.isPinned) + entries.filter { !$0.isPinned }
      )
    }
  }

  public func updateSettings(_ update: (inout ClipboardHistorySettings) -> Void) throws {
    try transaction { directory in
      var metadata = try readMetadata(in: directory)
      update(&metadata.settings)
      try write(metadata, to: metadataURL(in: directory))
      defer { DarwinNotification.post(Self.settingsDidChangeNotification) }
      _ = try editEntries(in: directory, settings: metadata.settings) { _, _ in }
    }
  }

  // The inspector runs only while enabled, under the same coordinated access as the
  // cursor and history update. The small metadata file is all that polling needs.
  @discardableResult
  public func recordChange(
    _ inspect: (ClipboardChangeCursor?) -> (cursor: ClipboardChangeCursor, text: String?)?
  ) throws -> Bool {
    try transaction { directory in
      var metadata = try readMetadata(in: directory)
      guard metadata.settings.isEnabled,
            let sample = inspect(metadata.cursor),
            !sample.cursor.isSameChange(as: metadata.cursor)
      else { return false }

      var recorded = false
      if let text = sample.text, !text.isEmpty, text.prefix(20_001).count <= 20_000 {
        _ = try editEntries(in: directory, settings: metadata.settings) { entries, date in
          var previous = entries.first { $0.text == text }
          entries.removeAll { $0.text == text }
          previous?.date = date
          entries.insert(previous ?? ClipboardHistoryEntry(
            id: UUID(), text: text, date: date, isPinned: false
          ), at: 0)
        }
        recorded = true
      }
      metadata.cursor = sample.cursor
      // If saving history fails, leave the cursor untouched so the change can be retried.
      try write(metadata, to: metadataURL(in: directory))
      return recorded
    }
  }

  public func setPinned(_ isPinned: Bool, id: UUID) throws {
    try edit { entries in
      if let index = entries.firstIndex(where: { $0.id == id }) {
        entries[index].isPinned = isPinned
      }
    }
  }

  public func delete(id: UUID) throws {
    try edit { $0.removeAll { $0.id == id } }
  }

  public func clear(includingPinned: Bool) throws {
    try edit { $0.removeAll { includingPinned || !$0.isPinned } }
  }

  private func edit(_ operation: (inout [ClipboardHistoryEntry]) -> Void) throws {
    try transaction { directory in
      let settings = try readMetadata(in: directory).settings
      _ = try editEntries(in: directory, settings: settings) { entries, _ in operation(&entries) }
    }
  }

  private func editEntries(
    in directory: URL,
    settings: ClipboardHistorySettings,
    _ operation: (inout [ClipboardHistoryEntry], Date) -> Void
  ) throws -> [ClipboardHistoryEntry] {
    let url = directory.appendingPathComponent("history.json")
    let stored = try read([ClipboardHistoryEntry].self, from: url)
    var entries = stored ?? []
    let date = now()
    if settings.isEnabled, settings.retention != .forever {
      let cutoff = date.addingTimeInterval(-TimeInterval(settings.retention.rawValue) * 86_400)
      entries.removeAll { !$0.isPinned && $0.date <= cutoff }
    }
    operation(&entries, date)
    var unpinned = 0
    entries.removeAll { entry in
      guard !entry.isPinned else { return false }
      unpinned += 1
      return unpinned > 200
    }
    if stored != entries {
      try write(entries, to: url)
    }
    return entries
  }

  private func metadataURL(in directory: URL) -> URL {
    directory.appendingPathComponent("state.json")
  }

  private func readMetadata(in directory: URL) throws -> Metadata {
    let url = metadataURL(in: directory)
    if let metadata = try read(Metadata.self, from: url) {
      return metadata
    }
    let metadata = Metadata()
    try write(metadata, to: url)
    return metadata
  }

  private func transaction<T>(_ operation: (URL) throws -> T) throws -> T {
    guard let directory else { throw StoreError.unavailable }
    Self.processLock.lock()
    defer { Self.processLock.unlock() }

    var result: Result<T, Error>?
    var coordinationError: NSError?
    let coordinator = NSFileCoordinator(filePresenter: nil)
    coordinator.coordinate(writingItemAt: directory, options: [], error: &coordinationError) { url in
      result = Result {
        if !self.files.fileExists(atPath: url.path) {
          try self.files.createDirectory(at: url, withIntermediateDirectories: true, attributes: [
            .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
          ])
        }
        guard self.files.isWritableFile(atPath: url.path) else { throw StoreError.unavailable }
        try self.excludeFromBackup(url)
        // Remove an interrupted write before any subsequent operation, including clear.
        try self.removeIfPresent(self.stagingURL(in: url))
        return try operation(url)
      }
    }
    // Keep Foundation errors (including JSON decoding diagnostics) inside the store.
    guard let result, coordinationError == nil, case .success(let value) = result else {
      throw StoreError.unavailable
    }
    return value
  }

  private func read<T: Decodable>(_ type: T.Type, from url: URL) throws -> T? {
    let data: Data
    do {
      data = try Data(contentsOf: url, options: .mappedIfSafe)
    } catch let error as NSError where error.domain == NSCocoaErrorDomain &&
        (error.code == NSFileReadNoSuchFileError || error.code == NSFileNoSuchFileError) {
      return nil
    }
    guard files.isWritableFile(atPath: url.path) else { throw StoreError.unavailable }
    do {
      return try JSONDecoder().decode(type, from: data)
    } catch is DecodingError {
      try files.removeItem(at: url)
      return nil
    }
  }

  private func stagingURL(in directory: URL) -> URL {
    directory.appendingPathComponent(".pending")
  }

  private func removeIfPresent(_ url: URL) throws {
    do {
      try files.removeItem(at: url)
    } catch let error as NSError where error.domain == NSCocoaErrorDomain &&
        (error.code == NSFileNoSuchFileError || error.code == NSFileReadNoSuchFileError) {
      // Already absent.
    }
  }

  private func write<T: Encodable>(_ value: T, to url: URL) throws {
    let staging = stagingURL(in: url.deletingLastPathComponent())
    defer { try? removeIfPresent(staging) }
    let protection = Data.WritingOptions.completeFileProtectionUntilFirstUserAuthentication
    // Write within the excluded directory and mark the staging file before filling it.
    try Data().write(to: staging, options: protection)
    try excludeFromBackup(staging)
    try JSONEncoder().encode(value).write(to: staging, options: protection)
    guard Darwin.rename(staging.path, url.path) == 0 else { throw StoreError.unavailable }
    try excludeFromBackup(url, reapply: true)
  }

  private func excludeFromBackup(_ url: URL, reapply: Bool = false) throws {
    if !reapply, try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true {
      return
    }
    var writableURL = url
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try writableURL.setResourceValues(values)
  }
}
