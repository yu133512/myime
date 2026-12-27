import HamsterKit
import UIKit
import UniformTypeIdentifiers
import XCTest

@testable import HamsterKeyboardKit

final class KeyboardSurfaceTests: XCTestCase {
  private enum Screen: String, CaseIterable {
    case nineKey = "nine-key"
    case fullKey = "26-key"
    case voice, functions, ai, clipboard, association
  }

  @MainActor
  func testToolbarOrderAndOptionalAppIcon() throws {
    let keyboard = makeKeyboard(context: KeyboardContext())
    let toolbar = try XCTUnwrap(keyboard.subviews.compactMap { $0 as? KeyboardToolbarView }.first)
    let expected = ["functions", "voice", "ai", "clipboard", "dismiss"]
    let buttons = descendants(of: toolbar).compactMap { $0 as? KeyboardSurfaceButton }
    XCTAssertEqual(buttons.map { $0.accessibilityIdentifier ?? "" }, expected)
    XCTAssertEqual(KeyboardToolbarView.controls(functions: true, app: true, dismiss: true),
                   [.functions, .voice, .ai, .clipboard, .app, .dismiss])
  }

  @MainActor
  func testAssociationsReplaceOnlyTheMiddleOfTheToolbar() throws {
    let keyboard = makeKeyboard(context: KeyboardContext())
    let toolbar = try XCTUnwrap(keyboard.subviews.compactMap { $0 as? KeyboardToolbarView }.first)
    func visible() -> Set<String> {
      Set(descendants(of: toolbar).compactMap { $0 as? KeyboardSurfaceButton }
        .filter { isVisible($0, in: toolbar) }.compactMap(\.accessibilityIdentifier))
    }
    keyboard.showAssociations([])
    XCTAssertEqual(visible(), ["functions", "voice", "ai", "clipboard", "dismiss"])

    var selected: [String] = []
    keyboard.onAssociation = { selected.append($0) }
    keyboard.onCloseAssociations = { [weak keyboard] in keyboard?.showAssociations([]) }
    keyboard.showAssociations(["的", "我们"])
    XCTAssertEqual(visible(), ["functions", "closeAssociation", "dismiss"])
    let words = descendants(of: toolbar).compactMap { $0 as? UIButton }.filter { !($0 is KeyboardSurfaceButton) }
      .filter { ["的", "我们"].contains($0.accessibilityIdentifier ?? "") }
    XCTAssertEqual(words.map { $0.configuration?.attributedTitle.map { String($0.characters) } }, ["的", "我们"])
    words.last?.sendActions(for: .touchUpInside)
    XCTAssertEqual(selected, ["我们"])

    descendants(of: toolbar).compactMap { $0 as? KeyboardSurfaceButton }
      .first { $0.accessibilityIdentifier == "closeAssociation" }?.sendActions(for: .touchUpInside)
    XCTAssertEqual(visible(), ["functions", "voice", "ai", "clipboard", "dismiss"])
  }

  @MainActor
  func testStationarySpaceHoldAndMovingBeforeHold() {
    let start = CGPoint(x: 10, y: 10)
    var hold = SpaceHoldIntent.pending
    XCTAssertFalse(hold.move(from: start, to: CGPoint(x: 12, y: 10)))
    XCTAssertTrue(hold.hold())
    XCTAssertFalse(hold.move(from: start, to: CGPoint(x: 30, y: 10)))
    XCTAssertEqual(hold, .voice)

    var drag = SpaceHoldIntent.pending
    XCTAssertTrue(drag.move(from: start, to: CGPoint(x: 30, y: 10)))
    XCTAssertFalse(drag.hold())
    XCTAssertEqual(drag, .cursor)

    let context = KeyboardContext()
    XCTAssertFalse(context.offersSpaceVoice)
    context.startSpaceVoice = { UUID() }
    XCTAssertTrue(context.offersSpaceVoice)
    context.spaceLongPressBehavior = .openLocaleContextMenu
    XCTAssertFalse(context.offersSpaceVoice)
  }

  @MainActor
  func testLightAndDarkKeyboardColors() {
    let light = UITraitCollection(userInterfaceStyle: .light)
    let dark = UITraitCollection(userInterfaceStyle: .dark)
    let context = KeyboardContext()
    context.setKeyboardType(.chineseNineGrid)
    let appearance = StandardKeyboardAppearance(keyboardContext: context)
    let letter = appearance.buttonStyle(for: .chineseNineGrid(Symbol(char: "ABC")), isPressed: false)
    let function = appearance.buttonStyle(for: .backspace, isPressed: false)
    let send = appearance.buttonStyle(for: .primary(.send), isPressed: false)

    XCTAssertEqual(letter.backgroundColor?.resolvedColor(with: light), .white)
    XCTAssertEqual(letter.backgroundColor?.resolvedColor(with: dark), UIColor.systemGray4.resolvedColor(with: dark))
    XCTAssertEqual(function.backgroundColor?.resolvedColor(with: light), UIColor.systemGray3.resolvedColor(with: light))
    XCTAssertEqual(function.backgroundColor?.resolvedColor(with: dark), UIColor.systemGray6.resolvedColor(with: dark))
    XCTAssertEqual(send.backgroundColor, .systemBlue)
    XCTAssertEqual(send.foregroundColor, .white)
    XCTAssertEqual(letter.cornerRadius, 9)
    XCTAssertNotEqual(appearance.backgroundStyle.backgroundColor?.resolvedColor(with: light),
                      appearance.backgroundStyle.backgroundColor?.resolvedColor(with: dark))
  }

  @MainActor
  func testCustomThemeSuppliesPanelColors() {
    var theme = HamsterKeyboardColor(userInterfaceStyle: .dark)
    theme.backColor = .black
    theme.buttonBackColor = .systemPurple
    theme.buttonFrontColor = .yellow
    theme.buttonPressedBackColor = .systemPink
    theme.buttonPressedFrontColor = .white
    let style = KeyboardSurfaceStyle(theme: theme)
    XCTAssertEqual(style.background, theme.backColor)
    XCTAssertEqual(style.card, theme.buttonBackColor)
    XCTAssertEqual(style.primary, theme.buttonBackColor)
    XCTAssertEqual(style.icon, theme.buttonFrontColor)
    XCTAssertEqual(style.pressed, theme.buttonPressedBackColor)
    XCTAssertEqual(style.pressedText, theme.buttonPressedFrontColor)
  }

  @MainActor
  func testPanelsStayWithin320PointsAndHaveDeterminateLayout() throws {
    let sizes: [(CGFloat, DeviceType, InterfaceOrientation, Bool)] = [
      (320, .phone, .portrait, false),
      (320, .pad, .portrait, true),
      (568, .phone, .landscapeLeft, false),
    ]
    for (width, device, orientation, floating) in sizes {
      for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
        let traits = UITraitCollection(traitsFrom: [
          UITraitCollection(userInterfaceStyle: .light),
          UITraitCollection(preferredContentSizeCategory: category),
        ])
        for screen in Screen.allCases {
          try withSurface(screen, traits: traits, width: width, device: device,
                          orientation: orientation, floating: floating) { surface in
            let relevant = descendants(of: surface).filter {
              $0 is KeyboardSurfaceButton || $0 is KeyboardButton || $0 is UIScrollView || $0 is UIStackView
            }
            // The words of the association row scroll sideways inside their scroll view.
            .filter { !($0.superview?.superview is KeyboardAssociationBar) }
            XCTAssertFalse(relevant.isEmpty, screen.rawValue)
            for view in relevant where isVisible(view, in: surface) {
              let frame = view.convert(view.bounds, to: surface)
              let name = "\(screen.rawValue) \(String(describing: type(of: view)))"
              XCTAssertFalse(view.hasAmbiguousLayout, name)
              XCTAssertGreaterThanOrEqual(frame.minX, -0.5, name)
              XCTAssertLessThanOrEqual(frame.maxX, surface.bounds.width + 0.5, name)
              if view is KeyboardSurfaceButton {
                XCTAssertGreaterThanOrEqual(frame.width, 44, name)
                XCTAssertGreaterThanOrEqual(frame.height, 40, name)
              }
              // Vertical scrolling is intentional at large sizes and in compact landscape.
              var ancestor = view.superview
              while let parent = ancestor, !(parent is UIScrollView) { ancestor = parent.superview }
              if ancestor == nil {
                XCTAssertGreaterThanOrEqual(frame.minY, -0.5, name)
                XCTAssertLessThanOrEqual(frame.maxY, surface.bounds.height + 0.5, name)
              }
            }
          }
        }
      }
    }
  }

  @MainActor
  func testKeyboardScreenshots() throws {
    for (style, name) in [(UIUserInterfaceStyle.light, "light"), (.dark, "dark")] {
      let traits = UITraitCollection(userInterfaceStyle: style)
      for screen in Screen.allCases {
        try withSurface(screen, traits: traits) { surface in
          let format = UIGraphicsImageRendererFormat()
          format.scale = 2
          format.opaque = true
          let image = UIGraphicsImageRenderer(bounds: surface.bounds, format: format).image { context in
            surface.layer.render(in: context.cgContext)
          }
          let attachment = XCTAttachment(data: try XCTUnwrap(image.pngData()), uniformTypeIdentifier: UTType.png.identifier)
          attachment.name = "myime-\(screen.rawValue)-\(name)"
          attachment.lifetime = .keepAlways
          add(attachment)
        }
      }
    }
  }

  @MainActor
  private func withSurface(_ screen: Screen, traits: UITraitCollection, width: CGFloat = 320,
                           device: DeviceType = .phone, orientation: InterfaceOrientation = .portrait,
                           floating: Bool = false, _ inspect: (UIView) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let context = KeyboardContext()
    context.deviceType = device
    context.interfaceOrientation = orientation
    context.isKeyboardFloating = floating
    context.traitCollection = traits
    context.startSpaceVoice = { nil }
    context.setKeyboardType(screen == .fullKey ? .chinese(.lowercased) : .chineseNineGrid)
    let keyboard = makeKeyboard(context: context)
    let host = UIViewController()
    let child = UIViewController()
    let height = context.heightOfToolbar + 4 * KeyboardLayoutConfiguration.standard(for: context).rowHeight
    host.view.frame = CGRect(x: 0, y: 0, width: width, height: height)
    child.view = keyboard
    host.addChild(child)
    host.setOverrideTraitCollection(traits, forChild: child)
    keyboard.frame = host.view.bounds
    host.view.addSubview(keyboard)
    child.didMove(toParent: host)
    // Traits, and with them the dark colors, only reach views inside a window.
    let window = UIWindow(frame: host.view.frame)
    window.overrideUserInterfaceStyle = traits.userInterfaceStyle
    window.rootViewController = host
    window.isHidden = false
    defer { window.isHidden = true }

    keyboard.makeAIPanel = { action, onReturn in
      KeyboardAIPanel(action: action, access: { .allowed }, readSource: { _ in .selection("我们明天下午见。") },
                      history: { [] }, isConfigured: { true }, perform: { _, _ in [] },
                      canReplace: { _ in true }, edit: { _, _ in .applied }, openSettings: {}, onReturn: onReturn)
    }
    let store = ClipboardHistoryStore(directory: directory)
    if screen == .clipboard {
      try store.updateSettings { $0.isEnabled = true }
      try store.recordChange { _ in (.init(count: 1, bootTime: 1), "会议时间：明天下午三点") }
      try store.recordChange { _ in (.init(count: 2, bootTime: 1), "请带上会议材料。") }
      let pinned = try XCTUnwrap(try store.snapshot().entries.last)
      try store.setPinned(true, id: pinned.id)
    }
    keyboard.makeClipboardPanel = { onReturn in
      KeyboardClipboardPanel(store: store, hasFullAccess: { true }, onInsert: { _ in }, onReturn: onReturn)
    }

    // The production toolbar opens the actual overlay. Disable animations only for deterministic layout capture.
    let animations = UIView.areAnimationsEnabled
    UIView.setAnimationsEnabled(false)
    defer { UIView.setAnimationsEnabled(animations) }
    switch screen {
    case .functions, .ai, .clipboard:
      let control = try XCTUnwrap(descendants(of: keyboard).compactMap { $0 as? KeyboardSurfaceButton }
        .first { $0.accessibilityIdentifier == screen.rawValue })
      control.sendActions(for: .touchUpInside)
    case .voice:
      let voice = KeyboardVoicePanel(style: keyboard.surfaceStyle)
      keyboard.addSubview(voice)
      NSLayoutConstraint.activate([
        voice.topAnchor.constraint(equalTo: keyboard.topAnchor),
        voice.bottomAnchor.constraint(equalTo: keyboard.bottomAnchor),
        voice.leadingAnchor.constraint(equalTo: keyboard.leadingAnchor),
        voice.trailingAnchor.constraint(equalTo: keyboard.trailingAnchor),
      ])
      voice.sendsTextToAI = true
      voice.render("正在听", text: "这段示例会显示在宿主输入框。", level: 0.74, canFinish: true, showsDraft: true)
    case .association:
      keyboard.showAssociations(["加班", "的", "是", "我们", "早上", "下午", "在"])
    case .nineKey, .fullKey: break
    }

    let surface = try XCTUnwrap(keyboard.subviews.last)
    switch screen {
    case .functions: XCTAssertTrue(surface is KeyboardFunctionPanelView)
    case .ai: XCTAssertTrue(surface is KeyboardAIPanel)
    case .clipboard: XCTAssertTrue(surface is KeyboardClipboardPanel)
    case .voice: XCTAssertTrue(surface is KeyboardVoicePanel)
    case .nineKey, .fullKey, .association: XCTAssertTrue(surface is KeyboardTouchView)
    }
    host.view.layoutIfNeeded()
    keyboard.layoutIfNeeded()
    XCTAssertEqual(keyboard.traitCollection.userInterfaceStyle, traits.userInterfaceStyle, screen.rawValue)
    XCTAssertEqual(keyboard.bounds.size, CGSize(width: width, height: height), screen.rawValue)
    try inspect(keyboard)
  }

  @MainActor
  private func makeKeyboard(context: KeyboardContext) -> KeyboardRootView {
    KeyboardRootView(keyboardLayoutProvider: StandardKeyboardLayoutProvider(
      keyboardContext: context, inputSetProvider: StandardInputSetProvider(keyboardContext: context)),
      appearance: StandardKeyboardAppearance(keyboardContext: context), actionHandler: PreviewKeyboardActionHandler(),
      keyboardContext: context, calloutContext: nil, rimeContext: RimeContext())
  }

  @MainActor
  private func descendants(of view: UIView) -> [UIView] {
    view.subviews.flatMap { child in
      // Only check app-owned layouts, leaving UIKit's internal cell and button views alone.
      if child is UIButton || child is UITableView || child is UICollectionView { return [child] }
      return [child] + descendants(of: child)
    }
  }

  @MainActor
  private func isVisible(_ view: UIView, in root: UIView) -> Bool {
    if view.isHidden { return false }
    guard view !== root, let parent = view.superview else { return true }
    return isVisible(parent, in: root)
  }
}
