import Foundation
import XCTest

@testable import HamsterKeyboardKit

final class KeyboardToolbarConfigurationTests: XCTestCase {
  func testOldConfigurationShowsSettingsButton() throws {
    let data = Data(#"{"toolbar":{"displayAppIconButton":false}}"#.utf8)
    let context = KeyboardContext()
    context.hamsterConfiguration = try JSONDecoder().decode(HamsterConfiguration.self, from: data)
    XCTAssertNil(context.hamsterConfiguration?.toolbar?.displaySettingsButton)
    XCTAssertTrue(context.displaySettingsButton)
  }

  func testExplicitFalseHidesSettingsButton() throws {
    let data = Data(#"{"toolbar":{"displaySettingsButton":false}}"#.utf8)
    let context = KeyboardContext()
    context.hamsterConfiguration = try JSONDecoder().decode(HamsterConfiguration.self, from: data)
    XCTAssertFalse(context.displaySettingsButton)
  }

  func testSettingsButtonPropertyListRoundTrip() throws {
    let values: [Bool?] = [nil, true, false]
    for visibility in values {
      let toolbar = KeyboardToolbarConfiguration(displaySettingsButton: visibility)
      let data = try PropertyListEncoder().encode(toolbar)
      let decoded = try PropertyListDecoder().decode(KeyboardToolbarConfiguration.self, from: data)
      XCTAssertEqual(decoded.displaySettingsButton, visibility)
    }
  }
}
