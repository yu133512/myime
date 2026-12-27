import HamsterKit
import XCTest

@testable import HamsterKeyboardKit

final class KeyboardAssociationTests: XCTestCase {
  private var directory: URL!
  private var defaults: UserDefaults!
  private let suite = "keyboard-association-\(UUID().uuidString)"

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
  }

  override func tearDown() {
    try? FileManager.default.removeItem(at: directory)
    defaults.removePersistentDomain(forName: suite)
  }

  @MainActor
  private func make(_ store: AssociationStore) -> (KeyboardAssociation, () -> [String]) {
    let association = KeyboardAssociation(store: store) {
      AssociationTable(data: Data("今天\t的 是 我们 晚上\n".utf8))
    }
    let row = Row()
    association.show = { row.words = $0 }
    return (association, { row.words })
  }

  private final class Row { var words: [String] = [] }

  @MainActor
  func testHabitsSurviveClosingTheKeyboardAndCanBeCleared() throws {
    let store = AssociationStore(directory: directory, defaults: defaults)
    let (association, words) = make(store)
    association.appear()
    for _ in 0 ..< 2 {
      association.committed("今天", isSecure: false)
      association.committed("加班", isSecure: false)
      association.reset()
    }
    association.disappear()
    XCTAssertEqual(store.load().next("今天").first?.count, 2)

    association.appear()
    association.committed("今天", isSecure: false)
    XCTAssertEqual(words(), ["加班", "的", "是", "我们", "晚上"])
    XCTAssertTrue(association.offers("加班"))
    association.disappear()
    XCTAssertEqual(words(), [])

    try store.clear()
    association.appear()
    association.committed("今天", isSecure: false)
    XCTAssertEqual(words(), ["的", "是", "我们", "晚上"])
    association.disappear()
  }

  @MainActor
  func testNothingIsOfferedOrLearnedInSecureFieldsOrWhenOff() {
    let store = AssociationStore(directory: directory, defaults: defaults)
    let (association, words) = make(store)
    association.appear()
    association.committed("今天", isSecure: true)
    association.committed("加班", isSecure: true)
    XCTAssertEqual(words(), [])
    association.disappear()
    XCTAssertEqual(store.load().size, 0)

    store.isEnabled = false
    association.appear()
    association.committed("今天", isSecure: false)
    XCTAssertEqual(words(), [])
    XCTAssertFalse(association.offers("的"))
    association.disappear()
  }

  @MainActor
  func testChangedTextRemovesTheRowAfterTheHostHasSettled() async throws {
    let (association, words) = make(AssociationStore(directory: directory, defaults: defaults))
    var before: String? = "好"
    var composing = false
    association.textBefore = { before }
    association.hasText = { before != nil }
    association.isComposing = { composing }
    association.appear()
    association.committed("今天", isSecure: false)

    // The host still reports the text from before the insertion, then catches up.
    association.textChanged()
    before = "好今天"
    try await Task.sleep(nanoseconds: 400_000_000)
    XCTAssertEqual(words().count, 4)

    before = "好今天ni"
    composing = true
    association.textChanged()
    try await Task.sleep(nanoseconds: 400_000_000)
    XCTAssertEqual(words().count, 4)

    composing = false
    before = "好今"
    association.textChanged()
    try await Task.sleep(nanoseconds: 400_000_000)
    XCTAssertEqual(words(), [])

    association.committed("今天", isSecure: false)
    before = nil
    association.textChanged()
    try await Task.sleep(nanoseconds: 400_000_000)
    XCTAssertEqual(words(), [])
    association.disappear()
  }
}
