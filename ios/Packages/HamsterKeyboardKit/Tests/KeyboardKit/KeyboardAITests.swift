import HamsterKit
import UIKit
import XCTest
@testable import HamsterKeyboardKit

final class KeyboardAITests: XCTestCase {
  func testSelectionTakesPriorityAndReplyDoesNotReadBeforeCursor() {
    func unexpectedContextRead() -> String? {
      XCTFail("Unexpected read of text before the cursor")
      return "context"
    }
    for action in AIAction.allCases {
      XCTAssertEqual(KeyboardAISource.choose(for: action, selected: "选区", before: unexpectedContextRead()),
                     .selection("选区"))
    }
    for action in [AIAction.polish, .correct, .translate] {
      XCTAssertEqual(KeyboardAISource.choose(for: action, selected: "", before: "光标前"), .beforeCursor("光标前"))
      XCTAssertNil(KeyboardAISource.choose(for: action, selected: nil, before: nil))
    }
    XCTAssertNil(KeyboardAISource.choose(for: .reply, selected: nil, before: unexpectedContextRead()))
  }

  func testReplyOffersFiveMostRecentMessagesWhenHistoryIsEnabled() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    var now = Date()
    let store = ClipboardHistoryStore(directory: directory, now: { now })
    XCTAssertTrue(KeyboardAISource.recentMessages(try store.snapshot()).isEmpty)
    XCTAssertTrue(KeyboardAISource.recentMessages(nil).isEmpty)
    for i in 1...7 {
      now = now.addingTimeInterval(1)
      XCTAssertTrue(try store.recordChange { _ in (.init(count: i, bootTime: 1), "消息 \(i)") })
    }
    let oldest = try XCTUnwrap(try store.snapshot().entries.last)
    try store.setPinned(true, id: oldest.id)
    XCTAssertEqual(KeyboardAISource.recentMessages(try store.snapshot()).map(\.text),
                   ["消息 7", "消息 6", "消息 5", "消息 4", "消息 3"])
    try store.updateSettings { $0.isEnabled = false }
    XCTAssertTrue(KeyboardAISource.recentMessages(try store.snapshot()).isEmpty)
  }

  func testReplacementRequiresExactSelectionOrCompleteSuffixAndCountsGraphemes() {
    let text = "👨‍👩‍👧‍👦e\u{301}"
    let selection = KeyboardAISource.selection(text)
    XCTAssertEqual(selection.deletionCount(selected: text, before: nil), 0)
    XCTAssertNil(selection.deletionCount(selected: "改过", before: text))
    XCTAssertNil(selection.deletionCount(selected: nil, before: text))
    XCTAssertNil(selection.deletionCount(selected: "👨‍👩‍👧‍👦é", before: text))

    let before = KeyboardAISource.beforeCursor(text)
    XCTAssertEqual(before.deletionCount(selected: nil, before: "较早的上下文" + text), 2)
    XCTAssertEqual(before.deletionCount(selected: "", before: text), 2)
    XCTAssertNil(before.deletionCount(selected: nil, before: "e\u{301}"))
    XCTAssertNil(before.deletionCount(selected: nil, before: text + "新字"))
    XCTAssertNil(before.deletionCount(selected: nil, before: nil))
    XCTAssertNil(before.deletionCount(selected: "选区", before: text))
    XCTAssertNil(KeyboardAISource.clipboard(text).deletionCount(selected: nil, before: text))
  }

  @MainActor
  func testPasswordAndMissingPermissionNeverReadSourceOrSend() {
    for isSecure in [true, false] {
      let access = KeyboardAIAccess(isSecure: isSecure, hasFullAccess: isSecure, isActive: true)
      XCTAssertEqual(access, isSecure ? .secure : .noFullAccess)
      let panel = makePanel(access: { access }, readSource: { _ in
        XCTFail("Blocked input must not be read")
        return .selection("private")
      }, perform: { _, _ in
        XCTFail("Blocked input must not be sent")
        return []
      })
      XCTAssertNil(panel.startRequest())
      XCTAssertTrue(labels(in: panel).contains(access.message ?? ""))
    }
  }

  @MainActor
  func testPermissionIsCheckedAgainBeforeSendingThePreview() async throws {
    var access = KeyboardAIAccess.allowed
    let panel = makePanel(access: { access }, perform: { _, _ in
      XCTFail("The request must not start after access changes")
      return []
    })
    let request = try XCTUnwrap(panel.startRequest())
    access = .noFullAccess
    await request.value
  }

  @MainActor
  func testChangingActionCancelsAndDiscardsLateResult() async throws {
    try await assertLateResultDiscarded { panel in
      let translate = try XCTUnwrap(self.descendants(of: panel).compactMap { $0 as? UIButton }
        .first { $0.accessibilityIdentifier == "ai-action-translate" })
      translate.sendActions(for: .touchUpInside)
      XCTAssertTrue(translate.isSelected)
      XCTAssertTrue(self.labels(in: panel).contains("新预览"))
    }
  }

  @MainActor
  func testReturningCancelsAndDiscardsLateResult() async throws {
    var returned = false
    try await assertLateResultDiscarded(onReturn: { returned = true }) { panel in
      let back = try XCTUnwrap(self.descendants(of: panel).compactMap { $0 as? UIButton }
        .first { $0.accessibilityIdentifier == "ai-return" })
      back.sendActions(for: .touchUpInside)
    }
    XCTAssertTrue(returned)
  }

  @MainActor
  func testLeavingWindowCancelsAndDiscardsLateResult() async throws {
    try await assertLateResultDiscarded { panel in
      XCTAssertNotNil(panel.window)
      panel.removeFromSuperview()
      XCTAssertNil(panel.window)
    }
  }

  @MainActor
  private func assertLateResultDiscarded(onReturn: @escaping () -> Void = {},
                                        afterStart: (KeyboardAIPanel) throws -> Void) async throws {
    let started = expectation(description: "Fake request started")
    var response: CheckedContinuation<[String], Never>?
    var cancelled = false
    let panel = makePanel(perform: { action, text in
      XCTAssertEqual(action, .polish)
      XCTAssertEqual(text, "原预览")
      let result: [String] = await withCheckedContinuation {
        response = $0
        started.fulfill()
      }
      cancelled = Task.isCancelled
      return result
    }, onReturn: onReturn)
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 240))
    window.addSubview(panel)
    defer {
      panel.removeFromSuperview()
      response?.resume(returning: [])
    }

    let request = try XCTUnwrap(panel.startRequest())
    await fulfillment(of: [started], timeout: 3)
    let pending = try XCTUnwrap(response)
    try afterStart(panel)
    response = nil
    pending.resume(returning: ["迟到的结果"])
    await request.value
    XCTAssertTrue(cancelled)
    XCTAssertFalse(labels(in: panel).contains("迟到的结果"))
  }

  @MainActor
  private func makePanel(
    access: @escaping () -> KeyboardAIAccess = { .allowed },
    readSource: @escaping (AIAction) -> KeyboardAISource? = { .selection($0 == .polish ? "原预览" : "新预览") },
    perform: @escaping @MainActor (AIAction, String) async throws -> [String],
    onReturn: @escaping () -> Void = {}
  ) -> KeyboardAIPanel {
    KeyboardAIPanel(action: .polish, access: access, readSource: readSource,
                    history: { XCTFail("Unexpected history read"); return [] },
                    isConfigured: { true }, perform: perform, canReplace: { _ in false },
                    edit: { _, _ in XCTFail("Unexpected edit"); return .unavailable },
                    openSettings: {}, onReturn: onReturn)
  }

  @MainActor
  private func descendants(of view: UIView) -> [UIView] {
    view.subviews.flatMap { [$0] + descendants(of: $0) }
  }

  @MainActor
  private func labels(in view: UIView) -> [String] {
    descendants(of: view).compactMap { ($0 as? UILabel)?.text }
  }
}
