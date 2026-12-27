import XCTest

@testable import HamsterKit

final class AssociationTests: XCTestCase {
  private let sample = AssociationTable(data: Data("今天\t的 是 我们 晚上\n吃\t饭 药\n我们\t的 可以\n晚上\t睡觉 吃\n".utf8))

  func testEveryLineOfTheBundledDataCanBeFound() throws {
    let table = try XCTUnwrap(AssociationTable.bundled())
    let lines = try String(contentsOf: XCTUnwrap(AssociationTable.bundledURL), encoding: .utf8).split(separator: "\n")
    XCTAssertEqual(lines.count, 69413)
    for line in lines {
      let fields = line.split(separator: "\t")
      if table.next(String(fields[0])) != fields[1].split(separator: " ").map(String.init) {
        return XCTFail(String(line))
      }
    }
    XCTAssertFalse(table.contains("今天今"))
    XCTAssertEqual(table.next(""), [])
    XCTAssertEqual(AssociationTable(data: Data()).next("今天"), [])
  }

  func testSuggestsAndContinuesWithTheChosenWord() {
    let session = AssociationSession(table: sample)
    session.committed("今天")
    XCTAssertEqual(session.suggestions, ["的", "是", "我们", "晚上"])
    session.committed("我们")
    XCTAssertEqual(session.context, "今天我们")
    XCTAssertEqual(session.suggestions, ["的", "可以"])
    session.reset()
    session.committed("去吃")
    XCTAssertEqual(session.suggestions, ["饭", "药"])
  }

  func testPersonalHabitsMoveToTheFront() {
    let session = AssociationSession(table: sample)
    for expected in [["的", "是", "我们", "加班", "晚上"], ["加班", "的", "是", "我们", "晚上"]] {
      session.committed("今天")
      session.committed("加班")
      session.reset()
      session.committed("今天")
      XCTAssertEqual(session.suggestions, expected)
      session.reset()
    }
    for _ in 0 ..< 2 {
      session.reset()
      session.committed("晚上吃饭")
    }
    session.reset()
    session.committed("晚上")
    XCTAssertEqual(session.suggestions.first, "吃")
  }

  func testPrivacyPunctuationAndHiding() {
    let session = AssociationSession(table: sample)
    session.committed("今天", learn: false)
    session.committed("加班", learn: false)
    XCTAssertEqual(session.habits.size, 0)
    for other in ["，", "ok", "8", "\n"] {
      session.committed("今天")
      session.committed(other)
      XCTAssertEqual(session.context, "")
      XCTAssertEqual(session.suggestions, [])
    }
    session.committed("今天")
    session.committed("，加班")
    XCTAssertEqual(session.context, "加班")
    XCTAssertEqual(session.habits.next("今天"), [])
    session.reset()
    session.committed("今天")
    session.hide()
    XCTAssertEqual(session.suggestions, [])
    session.committed("加班")
    XCTAssertEqual(session.habits.next("今天").map(\.next), ["加班"])
  }

  func testHabitsAreBoundedAndFollowNewFavourites() {
    let habits = AssociationHabits()
    for _ in 0 ..< 3 { habits.record("今天", next: "加班") }
    for index in 0 ..< AssociationHabits.limit * 2 { habits.record("前\(index)", next: "后") }
    XCTAssertLessThanOrEqual(habits.size, AssociationHabits.limit)
    XCTAssertEqual(habits.next("今天").map(\.next), ["加班"])
    XCTAssertEqual(habits.next("前0"), [])
    XCTAssertEqual(habits.text.split(separator: "\n").count, habits.size)

    let changed = AssociationHabits()
    for _ in 0 ..< 200 { changed.record("今天", next: "上班") }
    for _ in 0 ..< 30 { changed.record("今天", next: "休息") }
    XCTAssertEqual(changed.next("今天").first?.next, "休息")
  }

  func testStoreKeepsHabitsOutOfBackupsAndClears() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = "association-\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer {
      try? FileManager.default.removeItem(at: directory)
      defaults.removePersistentDomain(forName: suite)
    }
    let store = AssociationStore(directory: directory, defaults: defaults)
    XCTAssertTrue(store.isEnabled)
    store.isEnabled = false
    XCTAssertFalse(AssociationStore(directory: directory, defaults: defaults).isEnabled)

    XCTAssertEqual(store.load().size, 0)
    let habits = AssociationHabits()
    habits.record("今天", next: "加班")
    habits.record("今天", next: "休息")
    habits.record("今天", next: "休息")
    try store.save(habits)
    try store.save(habits)
    XCTAssertEqual(store.load().text, habits.text)
    XCTAssertEqual(store.load().next("今天").map(\.next), ["休息", "加班"])
    XCTAssertEqual(try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)

    let damaged = AssociationHabits(text: "坏行\n今天\t加班\tx\n\t空\t1\n今天\t多\t99\n" + habits.text)
    XCTAssertEqual(damaged.text, habits.text)
    try store.clear()
    try store.clear()
    XCTAssertEqual(store.load().size, 0)
    XCTAssertThrowsError(try AssociationStore(directory: nil, defaults: defaults).save(habits))
  }
}
