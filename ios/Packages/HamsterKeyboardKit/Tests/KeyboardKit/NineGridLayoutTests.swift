import UIKit
import XCTest
import Yams

@testable import HamsterKeyboardKit

final class NineGridLayoutTests: XCTestCase {
  @MainActor
  func testActionRowsAndReturnLabel() {
    let context = KeyboardContext()
    let proxy = PreviewTextDocumentProxy()
    context.textDocumentProxy = proxy
    context.setKeyboardType(.chineseNineGrid)
    let provider = ChineseNineGridLayoutProvider()

    func key(_ label: String) -> KeyboardAction { .chineseNineGrid(Symbol(char: label)) }
    let rows: KeyboardActionRows = [
      [key("@#"), key("ABC"), key("DEF"), .backspace],
      [key("GHI"), key("JKL"), key("MNO"), .cleanSpellingArea],
      [key("PQRS"), key("TUV"), key("WXYZ"), .primary(.return)],
      [.keyboardType(.classifySymbolic), .keyboardType(.numericNineGrid), .space, .keyboardType(.alphabetic(.lowercased))],
    ]
    XCTAssertEqual(provider.keyboardLayout(for: context).itemRows.map { $0.map(\.action) }, rows)
    XCTAssertEqual(rows[0][0].standardButtonText(for: context), "@#")
    XCTAssertEqual(rows[3][0].standardButtonText(for: context), "符号")
    XCTAssertEqual(rows[3][2].standardButtonText(for: context), "空格")

    let returnLabels: [(UIReturnKeyType, String)] = [
      (.default, "换行"), (.search, "搜索"), (.send, "发送"), (.done, "完成"),
    ]
    for (returnType, label) in returnLabels {
      proxy.returnKeyType = returnType
      let action = provider.keyboardReturnAction(for: context)
      XCTAssertEqual(provider.actions(context: context)[2].last, action)
      XCTAssertEqual(action.standardButtonText(for: context), label)
    }
  }

  @MainActor
  func testBothSpellingsSendAtSignThroughBothReleasePaths() {
    let controller = RecordingKeyboardController(nibName: nil, bundle: nil)
    controller.view = UIView()
    for label in ["@#", "@/."] {
      let action = KeyboardAction.chineseNineGrid(Symbol(char: label))
      action.standardReleaseAction?(controller)
      action.standardReleaseNoRimeAction?(controller)
    }
    XCTAssertEqual(controller.insertedText, ["@", "@", "@", "@"])
  }

  func testOldYAMLSwipeMatchesNewKeyAndNewEntryTakesPrecedence() throws {
    let oldAction = KeyboardAction.chineseNineGrid(Symbol(char: "@/."))
    let newAction = KeyboardAction.chineseNineGrid(Symbol(char: "@#"))
    let context = KeyboardContext()
    context.setKeyboardType(.chineseNineGrid)
    let provider = ChineseNineGridLayoutProvider()

    for includeNew in [false, true] {
      let newEntry = includeNew ? """

              - action: chineseNineGrid(@#)
                swipe:
                  - direction: down
                    action: character(2)
      """ : ""
      let yaml = """
      swipe:
        keyboardSwipe:
          - keyboardType: chineseNineGrid
            keys:
              - action: chineseNineGrid(@/.)
                swipe:
                  - direction: up
                    action: character(1)\(newEntry)
      """
      context.hamsterConfiguration = try YAMLDecoder().decode(HamsterConfiguration.self, from: yaml)
      XCTAssertEqual(context.keyboardSwipe[.chineseNineGrid]?[oldAction]?.first?.action, .character("1"))
      let key = provider.keyboardLayout(for: context).itemRows[0][0]
      XCTAssertEqual(key.action, newAction)
      XCTAssertEqual(key.swipes.map(\.direction), [includeNew ? .down : .up])
      XCTAssertEqual(key.swipes.map(\.action), [.character(includeNew ? "2" : "1")])
    }
  }

  @MainActor
  func testLanguageKeyLabelsAndEnglishReturnToSessionNineGrid() {
    let context = KeyboardContext()
    let english = KeyboardType.alphabetic(.lowercased)
    let nineGrid = KeyboardType.chineseNineGrid
    context.setSessionChineseLayout(nineGrid)
    context.setKeyboardType(nineGrid)

    let englishAction = ChineseNineGridLayoutProvider().actions(context: context)[3].last
    XCTAssertEqual(englishAction, .keyboardType(english))
    let chineseLabels = context.nineGridLanguageLabels(for: .keyboardType(english))
    XCTAssertEqual(chineseLabels?.primary, "中")
    XCTAssertEqual(chineseLabels?.secondary, "英")

    context.setKeyboardType(english)
    let englishProvider = iPhoneKeyboardLayoutProvider(inputSetProvider: StandardInputSetProvider(keyboardContext: context))
    let returnAction = KeyboardAction.keyboardType(nineGrid)
    XCTAssertTrue(englishProvider.bottomActions(for: context).contains(returnAction))
    let englishLabels = context.nineGridLanguageLabels(for: returnAction)
    XCTAssertEqual(englishLabels?.primary, "英")
    XCTAssertEqual(englishLabels?.secondary, "中")

    context.setKeyboardType(nineGrid)
    XCTAssertEqual(context.endSessionChineseLayout(), .chinese(.lowercased))
    XCTAssertEqual(context.selectKeyboard, .chinese(.lowercased))
  }

  func testFunctionPanelContainsClipboardVoiceAndAIForEachLayout() {
    let nine = KeyboardFunctionPanelItem.items(for: .chineseNineGrid, isTraditional: false)
    XCTAssertEqual(nine.map(\.title), ["AI 润色", "AI 回复", "翻译", "剪贴板", "切到 26 键", "简/繁", "语音", "设置"])
    XCTAssertEqual(nine.map(\.action), [.ai(.polish), .ai(.reply), .ai(.translate), .clipboard, .switchLayout(.chinese(.lowercased)), .toggleTraditional, .voice, .settings])
    XCTAssertEqual(nine.first { $0.action == .toggleTraditional }?.detail, "简")

    let full = KeyboardFunctionPanelItem.items(for: .chinese(.lowercased), isTraditional: true)
    XCTAssertEqual(full.map(\.title), ["AI 润色", "AI 回复", "翻译", "剪贴板", "切到九键", "简/繁", "语音", "设置"])
    XCTAssertEqual(full.map(\.action), [.ai(.polish), .ai(.reply), .ai(.translate), .clipboard, .switchLayout(.chineseNineGrid), .toggleTraditional, .voice, .settings])
    XCTAssertEqual(full.first { $0.action == .clipboard }?.symbol, "doc.on.clipboard")
    XCTAssertEqual(full.first { $0.action == .voice }?.symbol, "mic.fill")
    XCTAssertEqual(full.first { $0.action == .toggleTraditional }?.detail, "繁")
  }
}

private final class RecordingKeyboardController: KeyboardInputViewController {
  private(set) var insertedText: [String] = []

  override func viewDidLoad() {}

  override func insertText(_ text: String) {
    insertedText.append(text)
  }
}
