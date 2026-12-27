@testable import HamsterKeyboardKit
import XCTest

final class RimeStartupInputQueueTests: XCTestCase {
  func testReplaysCharactersAndControlsInOrder() {
    var queue = RimeStartupInputQueue<String>()
    queue.append("n", isCharacter: true)
    queue.append("i", isCharacter: true)
    queue.append("space")
    queue.append("return")

    var replayed: [String] = []
    queue.replay(engineAvailable: true) { key, engineAvailable in
      XCTAssertTrue(engineAvailable)
      replayed.append(key)
      return true
    }
    XCTAssertEqual(replayed, ["n", "i", "space", "return"])
    XCTAssertTrue(queue.isEmpty)
  }

  func testBackspaceUndoesLastCharacterAndFreesCapacity() {
    var queue = RimeStartupInputQueue<String>(limit: 3)
    queue.append("n", isCharacter: true)
    queue.append("i", isCharacter: true)
    queue.append("return")
    XCTAssertFalse(queue.append("overflow", isCharacter: true))
    XCTAssertTrue(queue.undoLastCharacter())
    XCTAssertTrue(queue.append("a", isCharacter: true))
    XCTAssertTrue(queue.undoLastCharacter())
    XCTAssertTrue(queue.undoLastCharacter())
    XCTAssertFalse(queue.undoLastCharacter())

    var replayed: [String] = []
    queue.replay(engineAvailable: true) { key, _ in
      replayed.append(key)
      return true
    }
    XCTAssertEqual(replayed, ["return"])
  }

  func testCancellationClearsQueueAndFocusChangeStopsReplay() {
    var queue = RimeStartupInputQueue<String>()
    queue.append("n", isCharacter: true)
    queue.removeAll()
    queue.replay(engineAvailable: false) { _, _ in XCTFail("Cancelled key replayed"); return true }

    queue.append("n", isCharacter: true)
    queue.append("i", isCharacter: true)
    var replayed: [String] = []
    queue.replay(engineAvailable: true) { key, _ in
      replayed.append(key)
      return false
    }
    XCTAssertEqual(replayed, ["n"])
    XCTAssertTrue(queue.isEmpty)
  }

  func testFailedStartupSendsEveryKeyToTheUnavailableEnginePath() {
    var queue = RimeStartupInputQueue<String>()
    queue.append("n", isCharacter: true)
    queue.append("4", isCharacter: true)
    queue.append(" ")
    queue.append("\n")

    var literal = ""
    queue.replay(engineAvailable: false) { key, engineAvailable in
      XCTAssertFalse(engineAvailable)
      literal.append(key)
      return true
    }
    XCTAssertEqual(literal, "n4 \n")
    XCTAssertTrue(queue.isEmpty)
  }
}
