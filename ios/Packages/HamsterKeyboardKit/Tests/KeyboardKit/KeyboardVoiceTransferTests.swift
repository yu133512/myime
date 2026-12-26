import XCTest
@testable import HamsterKeyboardKit

final class KeyboardVoiceTransferTests: XCTestCase {
  func testNoFullAccessDoesNotClearCompositionOrWriteRequest() {
    XCTAssertFalse(KeyboardVoiceTransfer.begin(
      hasFullAccess: false,
      beforeRequest: { XCTFail("Cleared composition without full access") },
      request: { XCTFail("Wrote request without full access") }
    ))
  }

  func testFullAccessClearsCompositionBeforeWritingRequest() {
    var steps: [String] = []
    XCTAssertTrue(KeyboardVoiceTransfer.begin(
      hasFullAccess: true,
      beforeRequest: { steps.append("clear") },
      request: { steps.append("request") }
    ))
    XCTAssertEqual(steps, ["clear", "request"])
  }

  func testSecureFieldDoesNotConsumeOrInsertResult() {
    XCTAssertNil(KeyboardVoiceTransfer.take(hasFullAccess: true, isSecure: true, isHostActive: true) {
      XCTFail("Read a voice result for a secure field")
      return "语音"
    })
  }

  func testNoFullAccessDoesNotConsumeResult() {
    XCTAssertNil(KeyboardVoiceTransfer.take(hasFullAccess: false, isSecure: false, isHostActive: true) {
      XCTFail("Read a voice result without full access")
      return "语音"
    })
  }

  func testNormalFieldCanReceiveResult() {
    XCTAssertEqual(KeyboardVoiceTransfer.take(hasFullAccess: true, isSecure: false, isHostActive: true) { "语音" }, "语音")
  }

  func testBackgroundHostLeavesResultForOneForegroundTake() {
    var pending: String? = "语音"
    var reads = 0
    let takePending = {
      reads += 1
      defer { pending = nil }
      return pending
    }

    XCTAssertNil(KeyboardVoiceTransfer.take(
      hasFullAccess: true, isSecure: false, isHostActive: false, result: takePending
    ))
    XCTAssertEqual(reads, 0)
    XCTAssertEqual(KeyboardVoiceTransfer.take(
      hasFullAccess: true, isSecure: false, isHostActive: true, result: takePending
    ), "语音")
    XCTAssertNil(KeyboardVoiceTransfer.take(
      hasFullAccess: true, isSecure: false, isHostActive: true, result: takePending
    ))
    XCTAssertEqual(reads, 2)
  }
}
