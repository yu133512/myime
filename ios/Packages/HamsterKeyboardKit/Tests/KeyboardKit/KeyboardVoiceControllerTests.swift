import HamsterKit
import UIKit
import XCTest
@testable import HamsterKeyboardKit

/// Drives the real voice controller from the tap to the text in the host's field.
@MainActor
final class KeyboardVoiceControllerTests: XCTestCase {
  private struct Setup {
    let window: UIWindow
    let keyboard: HostedKeyboard
    let voice: KeyboardVoiceController
    let store: VoiceSessionStore
    let directory: URL

    @MainActor
    var panel: KeyboardVoicePanel? { keyboard.view.subviews.compactMap { $0 as? KeyboardVoicePanel }.first }

    @MainActor
    func tap(_ caption: String) throws {
      func buttons(in view: UIView) -> [KeyboardSurfaceButton] {
        view.subviews.flatMap { ($0 as? KeyboardSurfaceButton).map { [$0] } ?? buttons(in: $0) }
      }
      let button = try XCTUnwrap(buttons(in: XCTUnwrap(panel)).first { $0.caption == caption })
      XCTAssertTrue(button.isEnabled, caption)
      button.sendActions(for: .touchUpInside)
    }
  }

  func testTextIsCleanedUpBeforeItIsCommitted() async throws {
    let setup = makeSetup()
    defer { tearDown(setup) }
    var received: [String] = []
    setup.voice.canRefine = { true }
    setup.voice.refineText = { text in
      received.append(text)
      try? await Task.sleep(nanoseconds: 500_000_000)
      return "你好，世界。"
    }
    try await speak("你好世界", in: setup)
    await wait { !received.isEmpty }
    XCTAssertTrue(setup.voice.isPresenting)
    XCTAssertEqual(setup.keyboard.host.committed, "")
    await wait { !setup.voice.isPresenting }
    XCTAssertEqual(received, ["你好世界"])
    XCTAssertEqual(setup.keyboard.host.committed, "你好，世界。")
    XCTAssertEqual(setup.keyboard.host.marked, "")
  }

  func testFailedCleanupKeepsTheSpokenText() async throws {
    let setup = makeSetup()
    defer { tearDown(setup) }
    setup.voice.canRefine = { true }
    setup.voice.refineText = { _ in nil }
    try await speak("你好世界", in: setup)
    await wait { !setup.voice.isPresenting }
    XCTAssertEqual(setup.keyboard.host.committed, "你好世界")
  }

  func testDisabledCleanupInsertsAtOnceWithoutSending() async throws {
    let setup = makeSetup()
    defer { tearDown(setup) }
    setup.voice.canRefine = { false }
    setup.voice.refineText = { _ in
      XCTFail("Text must stay on the device")
      return nil
    }
    try await speak("你好世界", in: setup)
    await wait { !setup.voice.isPresenting }
    XCTAssertEqual(setup.keyboard.host.committed, "你好世界")
  }

  func testLeavingOrChoosingTheOriginalDuringCleanupKeepsTheSpokenTextOnce() async throws {
    let leave: [@MainActor (Setup) throws -> Void] = [
      { $0.voice.hostActive(false) }, { $0.voice.disappear() }, { try $0.tap("用原文") },
    ]
    for action in leave {
      let setup = makeSetup()
      defer { tearDown(setup) }
      var started = false
      setup.voice.canRefine = { true }
      setup.voice.refineText = { _ in
        started = true
        try? await Task.sleep(nanoseconds: 600_000_000)
        return "不应出现"
      }
      try await speak("你好世界", in: setup)
      await wait { started }
      // Let the host apply the draft first, as it has long before a person can react.
      try await Task.sleep(nanoseconds: 300_000_000)
      try action(setup)
      XCTAssertEqual(setup.keyboard.host.committed, "你好世界")
      XCTAssertFalse(setup.voice.isPresenting)
      try await Task.sleep(nanoseconds: 700_000_000)
      XCTAssertEqual(setup.keyboard.host.committed, "你好世界")
    }
  }

  func testCancellingDuringCleanupRemovesTheDraft() async throws {
    let setup = makeSetup()
    defer { tearDown(setup) }
    var started = false
    setup.voice.canRefine = { true }
    setup.voice.refineText = { _ in
      started = true
      try? await Task.sleep(nanoseconds: 300_000_000)
      return "不应出现"
    }
    try await speak("你好世界", in: setup)
    await wait { started }
    try setup.tap("取消")
    try await Task.sleep(nanoseconds: 500_000_000)
    XCTAssertEqual(setup.keyboard.host.committed + setup.keyboard.host.marked, "")
    XCTAssertFalse(setup.voice.isPresenting)
  }

  /// Plays the main app's part through the real shared session file.
  private func speak(_ text: String, in setup: Setup) async throws {
    setup.voice.appear()
    setup.voice.start()
    let session = try XCTUnwrap(try setup.store.current())
    XCTAssertTrue(try setup.store.publish(.init(1, .recording, text: String(text.prefix(2)), level: 0.5),
                                          for: session.id))
    await wait { setup.keyboard.host.marked == String(text.prefix(2)) }
    try await Task.sleep(nanoseconds: 300_000_000)
    try setup.tap("说完了")
    XCTAssertEqual(try setup.store.current()?.command, .finish)
    XCTAssertTrue(try setup.store.publish(.init(2, .finished, text: text), for: session.id))
  }

  private func wait(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
    for _ in 0..<60 where !condition() {
      try? await Task.sleep(nanoseconds: 50_000_000)
    }
    XCTAssertTrue(condition(), "Timed out", file: file, line: line)
  }

  private func makeSetup() -> Setup {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = VoiceSessionStore(files: VoiceTransferStore(directory: directory))
    let keyboard = HostedKeyboard(nibName: nil, bundle: nil)
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 300))
    keyboard.view = UIView(frame: window.bounds)
    window.addSubview(keyboard.view)
    let voice = KeyboardVoiceController(keyboard: keyboard, direct: store)
    voice.launchInBackground = { _ in }
    return Setup(window: window, keyboard: keyboard, voice: voice, store: store, directory: directory)
  }

  private func tearDown(_ setup: Setup) {
    setup.voice.disappear()
    setup.keyboard.view.removeFromSuperview()
    try? FileManager.default.removeItem(at: setup.directory)
  }
}

private final class HostedKeyboard: KeyboardInputViewController {
  let host = HostField()
  override var textDocumentProxy: UITextDocumentProxy { host }
  override var hasFullAccess: Bool { true }
  override func viewDidLoad() {}
  override func viewWillAppear(_ animated: Bool) {}
  override func viewDidAppear(_ animated: Bool) {}
  override func viewWillDisappear(_ animated: Bool) {}
  override func viewDidDisappear(_ animated: Bool) {}
  override func viewDidLayoutSubviews() {}
  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {}
}

/// A text field that shows marked text in its context, like most apps do.
private final class HostField: PreviewTextDocumentProxy {
  private(set) var committed = ""
  private(set) var marked = ""

  override var documentContextBeforeInput: String? {
    get { committed + marked }
    set {}
  }

  override var hasText: Bool {
    get { !(committed + marked).isEmpty }
    set {}
  }

  override func insertText(_ text: String) {
    committed += text
    marked = ""
  }

  override func setMarkedText(_ markedText: String, selectedRange: NSRange) { marked = markedText }

  override func unmarkText() {
    committed += marked
    marked = ""
  }
}
