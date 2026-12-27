import Foundation
import XCTest
@testable import HamsterKit

final class VoiceSessionStoreTests: XCTestCase {
  private var directory: URL!
  private var date = Date(timeIntervalSince1970: 1000)
  private var store: VoiceSessionStore!
  private var peer: VoiceSessionStore!

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    store = VoiceSessionStore(files: VoiceTransferStore(directory: directory), now: { [unowned self] in self.date })
    peer = VoiceSessionStore(files: VoiceTransferStore(directory: directory), now: { [unowned self] in self.date })
  }

  override func tearDownWithError() throws {
    if FileManager.default.fileExists(atPath: directory.path) {
      try FileManager.default.removeItem(at: directory)
    }
  }

  func testHandshakePartialsFinishAndConsumeAcrossInstances() throws {
    let id = try store.begin(.background)
    let first = try XCTUnwrap(peer.current())
    XCTAssertEqual(first.id, id)
    XCTAssertEqual(first.level, .background)
    XCTAssertEqual(first.update.status, .waiting)
    XCTAssertFalse(try peer.publish(.init(1, .finished, text: "过早"), for: id))
    XCTAssertTrue(try peer.publish(.init(1, .recording, text: "你"), for: id))
    XCTAssertTrue(try peer.publish(.init(3, .recording, text: "你好", level: 0.5), for: id))
    XCTAssertFalse(try peer.publish(.init(2, .recording, text: "旧"), for: id))
    XCTAssertFalse(try peer.publish(.init(3, .recording, text: "重复"), for: id))
    XCTAssertEqual(try store.current()?.update.text, "你好")
    XCTAssertTrue(try store.command(.finish, for: id))
    XCTAssertTrue(try store.command(for: id))
    XCTAssertEqual(try peer.current()?.command, .finish)
    XCTAssertTrue(try peer.publish(.init(4, .finished, text: "你好。"), for: id))
    XCTAssertFalse(try peer.publish(.init(5, .recording, text: "迟到"), for: id))
    XCTAssertNil(try store.takeTerminal(for: UUID()))
    XCTAssertEqual(try store.takeTerminal(for: id)?.text, "你好。")
    XCTAssertNil(try peer.current())
    XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("session.json").path))
  }

  func testCancelAndRejectUpdatesFromPreviousOwner() throws {
    let former = try store.begin(.background)
    XCTAssertThrowsError(try peer.begin(.standby))
    try store.cancel(UUID())
    XCTAssertEqual(try peer.current()?.id, former)
    try store.cancel(former)
    XCTAssertNil(try peer.current())
    XCTAssertFalse(try peer.publish(.init(1, .recording, text: "迟到"), for: former))

    let next = try peer.begin(.standby)
    XCTAssertFalse(try store.command(.finish, for: former))
    XCTAssertFalse(try store.publish(.init(1, .failed), for: former))
    try store.cancel(former)
    XCTAssertEqual(try peer.current()?.id, next)
  }

  func testHeartbeatCutoffAndExpiration() throws {
    let id = try store.begin(.background)
    date.addTimeInterval(4.9)
    XCTAssertTrue(try store.command(for: id))
    let snapshot = try XCTUnwrap(peer.current())
    date.addTimeInterval(4.9)
    XCTAssertTrue(snapshot.hasLiveKeyboard(at: date))
    date.addTimeInterval(0.2)
    XCTAssertFalse(snapshot.hasLiveKeyboard(at: date))
    XCTAssertFalse(try store.command(for: id))
    XCTAssertFalse(try peer.publish(.init(1, .recording), for: id))
    let replacement = try peer.begin(.standby)
    XCTAssertNotEqual(replacement, id)
    date.addTimeInterval(90)
    XCTAssertNil(try store.current())
    XCTAssertNil(try peer.takeTerminal(for: replacement))
    XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("session.json").path))
  }

  func testAcknowledgementAfterDeadlineIsRejectedEvenWithLiveHeartbeat() throws {
    let cold = try store.begin(.background)
    date.addTimeInterval(2.9)
    XCTAssertTrue(try peer.publish(.init(1, .recording), for: cold))
    try store.cancel(cold)
    let late = try store.begin(.background)
    date.addTimeInterval(3)
    XCTAssertFalse(try peer.publish(.init(1, .recording), for: late))
    try store.cancel(late)

    let id = try store.begin(.standby)
    date.addTimeInterval(1)
    XCTAssertTrue(try store.command(for: id))
    date.addTimeInterval(0.51)
    XCTAssertFalse(try peer.publish(.init(1, .recording), for: id))
    XCTAssertEqual(try store.current()?.update.status, .waiting)
  }

  func testTerminalFailureKeepsAcknowledgementButNoPartialText() throws {
    let id = try store.begin(.standby)
    XCTAssertTrue(try peer.publish(.init(1, .recording, text: "草稿"), for: id))
    let error = VoiceSessionStore.Failure("audio.interruption", 1, "录音被中断。")
    XCTAssertTrue(try peer.publish(.init(2, .failed, failure: error), for: id))
    XCTAssertEqual(try store.current()?.acknowledged, true)
    let result = try XCTUnwrap(store.takeTerminal(for: id))
    XCTAssertEqual(result.failure, error)
    XCTAssertTrue(result.text.isEmpty)
  }
}
