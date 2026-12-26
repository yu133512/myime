//
//  StanderKeyboardAppearance.swift
//
//
//  Created by morse on 2023/11/2.
//

import XCTest

@testable import HamsterKeyboardKit

final class StanderKeyboardAppearanceTest: XCTestCase {
  override func setUpWithError() throws {
    // Put setup code here. This method is called before the invocation of each test method in the class.
  }

  override func tearDownWithError() throws {
    // Put teardown code here. This method is called after the invocation of each test method in the class.
  }

  func testExample() throws {
    let appearance = StandardKeyboardAppearance(keyboardContext: .preview)
    var key = Key(action: .symbol(Symbol(char: "http")))
    var fontSize = appearance.buttonFontSize(for: key)
    var fontWeight = appearance.buttonFontWeight(for: key)
    print("\(key.labelText) fontSize: \(fontSize), fontWeight: \(String(describing: fontWeight))")

    key = Key(action: .symbol(Symbol(char: ".com")))
    fontSize = appearance.buttonFontSize(for: key)
    fontWeight = appearance.buttonFontWeight(for: key)
    print("\(key.labelText) fontSize: \(fontSize), fontWeight: \(String(describing: fontWeight))")

    key = Key(action: .character("/"))
    fontSize = appearance.buttonFontSize(for: key)
    fontWeight = appearance.buttonFontWeight(for: key)
    print("\(key.labelText) fontSize: \(fontSize), fontWeight: \(String(describing: fontWeight))")
  }

  func testChineseNineGridFontSize() {
    let context = KeyboardContext()
    context.setKeyboardType(.chineseNineGrid)
    let appearance = StandardKeyboardAppearance(keyboardContext: context)

    for label in ["@#", "@/.", "ABC", "DEF", "GHI", "JKL", "MNO", "PQRS", "TUV", "WXYZ"] {
      let action = KeyboardAction.chineseNineGrid(Symbol(char: label))
      XCTAssertEqual(appearance.buttonFontSize(for: action), 17, label)
      XCTAssertEqual(appearance.buttonFontSize(for: Key(action: action)), 17, label)
    }
  }

  func testOtherLayoutsKeepTheirFontSizes() {
    let context = KeyboardContext()
    let appearance = StandardKeyboardAppearance(keyboardContext: context)
    let letter = KeyboardAction.character("a")
    // Default Chinese 26-key layout sizes the action using "A" and the Key using its labelText "a".
    XCTAssertEqual(appearance.buttonFontSize(for: letter), 23)
    XCTAssertEqual(appearance.buttonFontSize(for: Key(action: letter)), 26)

    context.setKeyboardType(.alphabetic(.lowercased))
    XCTAssertEqual(appearance.buttonFontSize(for: letter), 26)
    XCTAssertEqual(appearance.buttonFontSize(for: Key(action: letter)), 26)

    context.setKeyboardType(.numericNineGrid)
    let digitActions: [KeyboardAction] = [.character("2"), .symbol(Symbol(char: "2"))]
    for digit in digitActions {
      XCTAssertEqual(appearance.buttonFontSize(for: digit), 23)
      XCTAssertEqual(appearance.buttonFontSize(for: Key(action: digit)), 23)
    }
  }

  func testPerformanceExample() throws {
    // This is an example of a performance test case.
    self.measure {
      // Put the code you want to measure the time of here.
    }
  }
}
