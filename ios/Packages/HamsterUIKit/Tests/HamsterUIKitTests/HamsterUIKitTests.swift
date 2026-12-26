import HamsterUIKit
import XCTest

final class HamsterUIKitTests: XCTestCase {
  func testErrorMessageEqualityUsesIdentity() {
    let original = ErrorMessage(title: "Deployment failed", message: "Try again")
    var updated = original
    updated.message = "Check the configuration"
    let separate = ErrorMessage(title: original.title, message: original.message)

    XCTAssertEqual(original, updated)
    XCTAssertNotEqual(original, separate)
  }
}
