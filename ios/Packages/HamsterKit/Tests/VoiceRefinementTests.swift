import XCTest
@testable import HamsterKit

@MainActor
final class VoiceRefinementTests: XCTestCase {
  func testOnlyResultsThatStillMatchTheSpokenTextAreAccepted() {
    XCTAssertEqual(VoiceRefinement.accept("今天几点见面？", for: "今天几点见面"), "今天几点见面？")
    XCTAssertEqual(VoiceRefinement.accept("好。", for: "好"), "好。")
    XCTAssertEqual(VoiceRefinement.accept("第一句。\n 第二句。\n", for: "第一句第二句"), "第一句。第二句。")
    XCTAssertNil(VoiceRefinement.accept(" \n ", for: "你好"))
    XCTAssertNil(VoiceRefinement.accept(String(repeating: "长", count: 40), for: "今天天气怎么样"))
    XCTAssertNil(VoiceRefinement.accept("短", for: String(repeating: "长", count: 40)))
  }

  func testFailureTimeoutAndCancellationKeepTheSpokenText() async {
    let refined = await VoiceRefinement.refine("你好吗", timeout: 5) { $0 + "？" }
    XCTAssertEqual(refined, "你好吗？")
    let failed = await VoiceRefinement.refine("你好吗", timeout: 5) { _ in throw AIError.offline }
    XCTAssertNil(failed)

    let started = Date()
    let slow = await VoiceRefinement.refine("你好吗", timeout: 0.2) { text in
      try await Task.sleep(nanoseconds: 10_000_000_000)
      return text
    }
    XCTAssertNil(slow)
    XCTAssertLessThan(Date().timeIntervalSince(started), 5)

    let cancelled = Task { @MainActor in
      await VoiceRefinement.refine("你好吗", timeout: 10) { text in
        try await Task.sleep(nanoseconds: 10_000_000_000)
        return text
      }
    }
    cancelled.cancel()
    let result = await cancelled.value
    XCTAssertNil(result)
    XCTAssertLessThan(Date().timeIntervalSince(started), 8)
  }

  func testSwitchIsOnUntilTurnedOff() {
    let previous = VoiceRefinement.isEnabled
    defer { VoiceRefinement.isEnabled = previous }
    UserDefaults.hamster.removeObject(forKey: "voiceAIRefinement")
    XCTAssertTrue(VoiceRefinement.isEnabled)
    VoiceRefinement.isEnabled = false
    XCTAssertFalse(VoiceRefinement.isEnabled)
    XCTAssertFalse(VoiceRefinement.isAvailable)
  }

  func testSkippingThinkingIsOnUntilTurnedOff() {
    let previous = VoiceRefinement.skipsThinking
    defer { VoiceRefinement.skipsThinking = previous }
    UserDefaults.hamster.removeObject(forKey: "voiceAISkipsThinking")
    XCTAssertTrue(VoiceRefinement.skipsThinking)
    VoiceRefinement.skipsThinking = false
    XCTAssertFalse(VoiceRefinement.skipsThinking)
  }
}
