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

  func testToolbarButtonsDefaultToVisible() {
    let context = KeyboardContext()
    XCTAssertTrue(context.displaySettingsButton)
    XCTAssertTrue(context.displayKeyboardDismissButton)
  }

  func testLegacyDismissButtonFalseIsVisible() throws {
    let context = KeyboardContext()
    let data = Data(#"{"toolbar":{"displayKeyboardDismissButton":false}}"#.utf8)
    context.hamsterConfiguration = try JSONDecoder().decode(HamsterConfiguration.self, from: data)
    XCTAssertEqual(context.hamsterConfiguration?.toolbar?.displayKeyboardDismissButton, false)
    XCTAssertTrue(context.displayKeyboardDismissButton)
  }

  func testExplicitDismissVisibilitySurvivesPropertyListRoundTrip() throws {
    for visibility in [false, true] {
      let data = try PropertyListEncoder().encode(
        KeyboardToolbarConfiguration(displayKeyboardDismissButton: !visibility, showKeyboardDismissButton: visibility)
      )
      let toolbar = try PropertyListDecoder().decode(KeyboardToolbarConfiguration.self, from: data)
      let context = KeyboardContext()
      context.hamsterConfiguration = HamsterConfiguration(toolbar: toolbar)
      XCTAssertEqual(context.displayKeyboardDismissButton, visibility)
    }
  }
}
