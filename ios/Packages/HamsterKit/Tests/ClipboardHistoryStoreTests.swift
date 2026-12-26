import Foundation
import XCTest
@testable import HamsterKit

final class ClipboardHistoryStoreTests: XCTestCase {
  private var directory: URL!
  private var date = Date(timeIntervalSince1970: 1_700_000_000)
  private var count = 0

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
  }

  override func tearDownWithError() throws {
    if FileManager.default.fileExists(atPath: directory.path) {
      try FileManager.default.removeItem(at: directory)
    }
  }

  private func makeStore() -> ClipboardHistoryStore {
    ClipboardHistoryStore(directory: directory, now: { self.date })
  }

  @discardableResult
  private func capture(_ text: String, using store: ClipboardHistoryStore) throws -> Bool {
    count += 1
    let cursor = ClipboardChangeCursor(count: count, bootTime: 100)
    return try store.recordChange { _ in (cursor, text) }
  }

  func testPersistsHistoryAndDeduplicatesWithoutLosingPin() throws {
    let first = makeStore()
    let defaults = try first.snapshot().settings
    XCTAssertTrue(defaults.isEnabled)
    XCTAssertEqual(defaults.retention, .thirtyDays)
    try capture("alpha", using: first)
    try capture("beta", using: first)
    let alpha = try XCTUnwrap(first.snapshot().entries.last)
    try first.setPinned(true, id: alpha.id)

    let second = makeStore()
    try capture("gamma", using: second)
    date = date.addingTimeInterval(60)
    try capture("alpha", using: second)

    let entries = try first.snapshot().entries
    XCTAssertEqual(entries.map(\.text), ["alpha", "gamma", "beta"])
    XCTAssertEqual(entries.first?.id, alpha.id)
    XCTAssertEqual(entries.first?.isPinned, true)
    XCTAssertEqual(entries.first?.date, date)
    try first.setPinned(false, id: alpha.id)
    XCTAssertEqual(try second.snapshot().entries.first?.id, alpha.id)
  }

  func testEnforcesUnpinnedLimitAndCharacterLimit() throws {
    let store = makeStore()
    try capture("fixed", using: store)
    try store.setPinned(true, id: XCTUnwrap(store.snapshot().entries.first).id)
    for number in 0...200 {
      try capture("entry \(number)", using: store)
    }
    let atLimit = String(repeating: "文", count: 20_000)
    XCTAssertTrue(try capture(atLimit, using: store))
    XCTAssertFalse(try capture(atLimit + "文", using: store))
    let entries = try store.snapshot().entries
    XCTAssertEqual(entries.count, 201)
    XCTAssertEqual(entries.first?.text, "fixed")
    XCTAssertEqual(entries.dropFirst().first?.text.count, 20_000)
    XCTAssertEqual(entries.last?.text, "entry 2")
  }

  func testRetentionOptionsAndFixedItems() throws {
    let store = makeStore()
    let start = date
    for retention in ClipboardRetention.allCases {
      date = start
      try store.clear(includingPinned: true)
      try store.updateSettings { $0.retention = retention }
      try capture("retained", using: store)
      try store.setPinned(true, id: XCTUnwrap(store.snapshot().entries.first).id)
      try capture("expiring", using: store)
      let interval = TimeInterval((retention == .forever ? 365 : retention.rawValue) * 86_400)
      date = start.addingTimeInterval(interval - 1)
      XCTAssertEqual(try store.snapshot().entries.count, 2)
      date = start.addingTimeInterval(interval)
      XCTAssertEqual(try store.snapshot().entries.map(\.text),
                     retention == .forever ? ["retained", "expiring"] : ["retained"])
    }
  }

  func testSearchDeleteAndClear() throws {
    let store = makeStore()
    try capture("Find ALPHA here", using: store)
    try store.setPinned(true, id: XCTUnwrap(store.snapshot().entries.first).id)
    try capture("alpha again", using: store)
    try capture("beta", using: store)
    let entries = try store.snapshot().entries
    XCTAssertEqual(entries.filter { $0.matches("aLpHa") }.count, 2)
    XCTAssertEqual(entries.filter { $0.matches("") }.count, 3)
    XCTAssertFalse(entries.contains { $0.matches("absent") })
    try store.delete(id: XCTUnwrap(entries.first { $0.text == "beta" }).id)
    XCTAssertEqual(try store.snapshot().entries.count, 2)
    try store.clear(includingPinned: false)
    XCTAssertEqual(try store.snapshot().entries.map(\.text), ["Find ALPHA here"])
    try store.clear(includingPinned: true)
    XCTAssertTrue(try store.snapshot().entries.isEmpty)
  }

  func testPersistedCursorAndDisabledGate() throws {
    let first = makeStore()
    try capture("saved", using: first)
    let second = makeStore()
    XCTAssertFalse(try second.recordChange { previous in
      XCTAssertEqual(previous?.count, 1)
      return (ClipboardChangeCursor(count: 1, bootTime: 100), "duplicate")
    })
    try first.updateSettings { $0.isEnabled = false }
    date = date.addingTimeInterval(90 * 86_400)
    XCTAssertFalse(try second.recordChange { _ in
      XCTFail("The disabled store invoked its clipboard inspector")
      return nil
    })
    XCTAssertEqual(try second.snapshot().entries.count, 1)
    try first.updateSettings { $0.isEnabled = true }
    XCTAssertTrue(try capture("new", using: second))
    XCTAssertEqual(try first.snapshot().entries.map(\.text), ["new"])
  }

  func testRebuildsCorruptHistoryAndRemovesStagingFile() throws {
    let store = makeStore()
    try capture("original", using: store)
    let url = directory.appendingPathComponent("history.json")
    try Data("broken".utf8).write(to: url)
    try Data("interrupted".utf8).write(to: directory.appendingPathComponent(".pending"))
    XCTAssertTrue(try makeStore().snapshot().entries.isEmpty)
    try capture("recovered", using: store)
    XCTAssertEqual(try makeStore().snapshot().entries.map(\.text), ["recovered"])
    XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: directory.path)),
                   ["history.json", "state.json"])
  }

  func testMissingContainerAndUnwritableDirectory() throws {
    XCTAssertThrowsError(try ClipboardHistoryStore(directory: nil).snapshot())
    let store = makeStore()
    _ = try store.snapshot()
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) }
    XCTAssertThrowsError(try store.snapshot())
    XCTAssertThrowsError(try store.recordChange { _ in
      XCTFail("The unavailable store invoked its clipboard inspector")
      return nil
    })
  }

  func testExcludesDirectoryAndReplacementFilesFromBackup() throws {
    let store = makeStore()
    try capture("first", using: store)
    try capture("replacement", using: store)
    for url in [directory!, directory.appendingPathComponent("history.json"), directory.appendingPathComponent("state.json")] {
      let values = try url.resourceValues(forKeys: [.isExcludedFromBackupKey])
      XCTAssertEqual(values.isExcludedFromBackup, true)
    }
  }

  func testTwoStoresAlternateAndKeepAllWrites() throws {
    let first = makeStore()
    let second = makeStore()
    for index in 0..<20 {
      try capture("item \(index)", using: index.isMultiple(of: 2) ? first : second)
    }
    let expected = (0..<20).reversed().map { "item \($0)" }
    XCTAssertEqual(try first.snapshot().entries.map(\.text), expected)
    XCTAssertEqual(try second.snapshot().entries.map(\.text), expected)
  }
}
