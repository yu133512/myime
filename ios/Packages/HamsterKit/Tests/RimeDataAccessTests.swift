import Foundation
import HamsterKit
import XCTest

final class RimeDataAccessTests: XCTestCase {
  func testDeploymentAndSyncKeepKeyboardDatabaseWithEitherOverrideSetting() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? files.removeItem(at: root) }

    let keyboard = root.appendingPathComponent("keyboard")
    let sandbox = root.appendingPathComponent("sandbox")
    let name = WanxiangSnapshot.database
    let active = keyboard.appendingPathComponent(name)
    let local = sandbox.appendingPathComponent(name)
    try files.createDirectory(at: active, withIntermediateDirectories: true)
    try files.createDirectory(at: local, withIntermediateDirectories: true)
    let record = "000001.log"
    let custom = "custom_phrase.txt"
    try Data("keyboard".utf8).write(to: active.appendingPathComponent(record))
    for override in [true, false] {
      try Data("keyboard custom".utf8).write(to: keyboard.appendingPathComponent(custom))
      try Data("stale".utf8).write(to: local.appendingPathComponent(record))
      try Data("sandbox custom".utf8).write(to: sandbox.appendingPathComponent(custom))
      try RimeDataAccess.prepareUserData(from: keyboard, to: sandbox, overrideExtraDictionaries: override) {
        try files.removeItem(at: sandbox.appendingPathComponent(custom))
        try files.copyItem(at: keyboard.appendingPathComponent(custom), to: sandbox.appendingPathComponent(custom))
      }
      XCTAssertEqual(try Data(contentsOf: local.appendingPathComponent(record)), Data("keyboard".utf8))
      let expectedCustom = override ? "sandbox custom" : "keyboard custom"
      XCTAssertEqual(try Data(contentsOf: sandbox.appendingPathComponent(custom)), Data(expectedCustom.utf8))
      try RimeDataAccess.replaceItem(copying: sandbox, at: keyboard)
      XCTAssertEqual(try Data(contentsOf: active.appendingPathComponent(record)), Data("keyboard".utf8))
    }
  }

  func testExclusiveLeaseAndFailedReplacementProtectLiveDatabase() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? files.removeItem(at: root) }
    let active = root.appendingPathComponent(WanxiangSnapshot.database)
    try files.createDirectory(at: active, withIntermediateDirectories: true)
    let entry = active.appendingPathComponent("CURRENT")
    try Data("original".utf8).write(to: entry)
    let lease = try RimeDataAccess.acquire(at: root)
    try lease.withLease {
      XCTAssertThrowsError(try RimeDataAccess.acquire(at: root)) { XCTAssertTrue($0 is RimeDataAccess.Busy) }
      XCTAssertThrowsError(try RimeDataAccess.replaceItem(copying: root.appendingPathComponent("missing"), at: active))
      XCTAssertEqual(try Data(contentsOf: entry), Data("original".utf8))
      XCTAssertFalse(try files.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix(".myime-rime-") })
    }
  }

  func testRestorePublishesBackedUpDatabasesTogether() throws {
    try checkRestore(withDictionaries: true, shouldFail: false)
  }

  func testRestoreWithoutDatabasesKeepsKeyboardData() throws {
    try checkRestore(withDictionaries: false, shouldFail: false)
  }

  func testSandboxFailureDoesNotPublishAnyKeyboardDatabase() throws {
    try checkRestore(withDictionaries: true, shouldFail: true)
  }

  private func checkRestore(withDictionaries: Bool, shouldFail: Bool) throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? files.removeItem(at: root) }
    let backup = root.appendingPathComponent("backup")
    let keyboard = root.appendingPathComponent("keyboard")
    try files.createDirectory(at: backup, withIntermediateDirectories: true)
    let names = [WanxiangSnapshot.database, "second.userdb"]
    let record = "CURRENT"
    for name in names {
      let current = keyboard.appendingPathComponent(name)
      try files.createDirectory(at: current, withIntermediateDirectories: true)
      try Data("original".utf8).write(to: current.appendingPathComponent(record))
      if withDictionaries {
        let archived = backup.appendingPathComponent(name)
        try files.createDirectory(at: archived, withIntermediateDirectories: true)
        try Data("backup".utf8).write(to: archived.appendingPathComponent(record))
      }
    }
    let custom = keyboard.appendingPathComponent("custom_phrase.txt")
    try Data("keyboard configuration".utf8).write(to: custom)
    try Data("other backup content".utf8).write(to: backup.appendingPathComponent("custom_phrase.txt"))
    let lease = try RimeDataAccess.acquire(at: root)
    enum RestoreError: Error { case sandbox }
    var ranSandboxRestore = false
    func restore() throws -> Bool {
      try lease.withLease {
        try RimeDataAccess.restoreKeyboardUserDictionaries(from: backup, to: keyboard) {
          ranSandboxRestore = true
          for name in names {
            let entry = keyboard.appendingPathComponent(name).appendingPathComponent(record)
            XCTAssertEqual(try Data(contentsOf: entry), Data("original".utf8))
          }
          if shouldFail { throw RestoreError.sandbox }
        }
      }
    }
    if shouldFail {
      XCTAssertThrowsError(try restore()) { XCTAssertTrue($0 is RestoreError) }
    } else {
      XCTAssertEqual(try restore(), withDictionaries)
    }
    XCTAssertTrue(ranSandboxRestore)
    for name in names {
      let entry = keyboard.appendingPathComponent(name).appendingPathComponent(record)
      let expected = withDictionaries && !shouldFail ? "backup" : "original"
      XCTAssertEqual(try Data(contentsOf: entry), Data(expected.utf8))
    }
    XCTAssertEqual(try Data(contentsOf: custom), Data("keyboard configuration".utf8))
  }
}
