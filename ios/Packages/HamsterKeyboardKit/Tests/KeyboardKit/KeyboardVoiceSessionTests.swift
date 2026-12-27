import Foundation
import HamsterKit
import XCTest
@testable import HamsterKeyboardKit

final class KeyboardVoiceSessionTests: XCTestCase {
  private struct FakeService {
    let id = UUID()

    func recording(_ sequence: Int, _ text: String = "") -> VoiceSessionStore.Update {
      .init(sequence, .recording, text: text, level: 0.25)
    }

    func finish(_ sequence: Int, _ text: String) -> VoiceSessionStore.Update {
      .init(sequence, .finished, text: text)
    }
  }

  func testMissingAcknowledgementsOpenTheAppOnce() {
    let service = FakeService()
    var background = KeyboardVoiceSession(attempt: .background, id: service.id)
    XCTAssertEqual(background.timeout(), .fallback)
    XCTAssertEqual(background.receive(service.recording(1), id: service.id), .ignored)

    let standby = FakeService()
    var waiting = KeyboardVoiceSession(attempt: .standby, id: standby.id)
    XCTAssertEqual(waiting.timeout(), .fallback)
    XCTAssertEqual(waiting.receive(standby.finish(2, "迟到"), id: standby.id), .ignored)
    XCTAssertNil(KeyboardVoiceSession.Attempt.setupStandby.directLevel)
  }

  func testSendAndRejectOutOfOrderAndOldUpdates() {
    let service = FakeService()
    var session = KeyboardVoiceSession(attempt: .standby, id: service.id)
    XCTAssertEqual(session.receive(service.recording(2, "你好"), id: UUID()), .ignored)
    XCTAssertEqual(session.receive(service.recording(2, "你好"), id: service.id), .listening("你好", 0.25))
    XCTAssertEqual(session.timeout(), .ignored)
    XCTAssertEqual(session.receive(service.recording(1, "旧消息"), id: service.id), .ignored)
    session.backspace()
    XCTAssertEqual(session.transcript, "你")
    session.finish(send: true)
    session.finish(send: false)
    XCTAssertEqual(session.receive(service.finish(3, "你好！"), id: service.id), .completed("你！", send: true))
    XCTAssertEqual(session.receive(service.finish(4, "重复"), id: service.id), .ignored)
  }

  func testFailedBeforeAndAfterRecording() {
    let service = FakeService()
    let permission = VoiceSessionStore.Failure("audio.permission", 1, "需要麦克风权限")
    let failure = VoiceSessionStore.Update(2, .failed, failure: permission)
    var waiting = KeyboardVoiceSession(attempt: .background, id: service.id)
    XCTAssertEqual(waiting.receive(failure, id: service.id), .fallback)

    var recording = KeyboardVoiceSession(attempt: .background, id: service.id)
    XCTAssertEqual(recording.receive(failure, id: service.id, acknowledged: true), .failed("需要麦克风权限"))
  }

  func testMarkedTextCommitsAndCancelClearsOnlyMarkedText() {
    let empty = KeyboardVoiceDraft.Context(before: nil, selected: nil, after: nil, hasText: false)
    let marked = KeyboardVoiceDraft.Context(before: "你好", selected: nil, after: nil, hasText: true)
    var draft = KeyboardVoiceDraft()
    XCTAssertEqual(draft.show("你好", context: empty), [.mark("你好")])
    draft.verify(marked)
    XCTAssertEqual(draft.finish("你好。", send: true, context: marked),
                   [.mark("你好。"), .unmark, .newline])
    XCTAssertEqual(draft.show("你好", context: empty), [.mark("你好")])
    draft.verify(marked)
    XCTAssertEqual(draft.cancel(), [.clearMark])
  }

  func testUnconfirmedMarkStaysLiveThenIsClearedAndPlainTextIsInsertedOnce() {
    let context = KeyboardVoiceDraft.Context(before: "前文", selected: nil, after: nil, hasText: true)
    var draft = KeyboardVoiceDraft()
    XCTAssertEqual(draft.show("临时", context: context), [.mark("临时")])
    draft.verify(context)
    XCTAssertEqual(draft.show("识别结果", context: context), [.mark("识别结果")])
    XCTAssertEqual(draft.finish("最终结果", send: false, context: context), [.clearMark, .insert("最终结果")])
    XCTAssertEqual(draft.show("临时", context: context), [.mark("临时")])
    draft.verify(context)
    XCTAssertEqual(draft.cancel(), [.clearMark])
  }

  func testCancelRestoresTheSelectionReplacedByMarkedText() {
    let selection = KeyboardVoiceDraft.Context(before: "前", selected: "原文", after: "后", hasText: true)
    let marked = KeyboardVoiceDraft.Context(before: "前草稿", selected: nil, after: "后", hasText: true)
    var draft = KeyboardVoiceDraft()
    XCTAssertEqual(draft.show("草稿", context: selection), [.mark("草稿")])
    draft.verify(marked)
    XCTAssertEqual(draft.cancel(), [.mark("原文"), .unmark])
  }

  func testTargetRejectsAnotherDocumentAndSecureField() {
    let proxy = NSObject()
    let input = NSObject()
    let anotherInput = NSObject()
    let document = UUID()
    let target = KeyboardVoiceTarget(document: document, input: ObjectIdentifier(input),
                                     proxy: ObjectIdentifier(proxy))
    XCTAssertTrue(target.accepts(document: document, input: ObjectIdentifier(input),
                                 proxy: ObjectIdentifier(proxy), secure: false))
    XCTAssertFalse(target.accepts(document: document, input: ObjectIdentifier(input),
                                  proxy: ObjectIdentifier(proxy), secure: true))
    XCTAssertFalse(target.accepts(document: UUID(), input: ObjectIdentifier(input),
                                  proxy: ObjectIdentifier(proxy), secure: false))
    let noIdentifier = KeyboardVoiceTarget(document: nil, input: ObjectIdentifier(input),
                                           proxy: ObjectIdentifier(proxy))
    XCTAssertTrue(noIdentifier.accepts(document: nil, input: ObjectIdentifier(input),
                                      proxy: ObjectIdentifier(proxy), secure: false))
    XCTAssertFalse(noIdentifier.accepts(document: nil, input: ObjectIdentifier(anotherInput),
                                       proxy: ObjectIdentifier(proxy), secure: false))
    // Recreated input objects do not matter while the document is the same.
    XCTAssertTrue(target.accepts(document: document, input: ObjectIdentifier(anotherInput),
                                 proxy: ObjectIdentifier(proxy), secure: false))
    XCTAssertFalse(target.accepts(document: document, input: ObjectIdentifier(input),
                                  proxy: ObjectIdentifier(anotherInput), secure: false))
  }
}
