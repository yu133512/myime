//
//  KeyboardToolbarView.swift
//
//
//  Created by morse on 2023/8/19.
//

import Combine
import HamsterKit
import HamsterUIKit
import UIKit

/**
 键盘工具栏

 用于显示：
 1. 候选文字，包含横向部分文字显示及下拉显示全部文字
 2. 常用功能视图
 */
class KeyboardToolbarView: NibLessView {
  private let appearance: KeyboardAppearance
  private let actionHandler: KeyboardActionHandler
  private let keyboardContext: KeyboardContext
  private let rimeContext: RimeContext
  private var style: CandidateBarStyle
  private var userInterfaceStyle: UIUserInterfaceStyle
  private var subscriptions = Set<AnyCancellable>()

  static let openSettingsAction = KeyboardAction.url(URL(string: "\(HamsterConstants.appURL)/main"), id: "openHamster")

  static let openVoiceAction = KeyboardAction.url(URL(string: VoiceTransferStore.route), id: "openVoice")

  var onVoice: (() -> Void)?
  var onToggleFunctions: (() -> Void)?

  enum Control: String {
    case functions, voice, ai, clipboard, app, dismiss
  }

  static func controls(functions: Bool, app: Bool, dismiss: Bool) -> [Control] {
    (functions ? [.functions] : []) + [.voice, .ai, .clipboard] +
      (app ? [.app] : []) + (dismiss ? [.dismiss] : [])
  }

  var onAI: (() -> Void)?
  var onClipboard: (() -> Void)?

  var onAssociation: ((String) -> Void)?
  var onCloseAssociations: (() -> Void)?

  private var associationBar: KeyboardAssociationBar?

  private let commonFunctionBar = UIView()
  private let controls = UIStackView()

  /// 候选文字视图
  lazy var candidateBarView: CandidateBarView = {
    let view = CandidateBarView(
      style: style,
      actionHandler: actionHandler,
      keyboardContext: keyboardContext,
      rimeContext: rimeContext
    )
    return view
  }()

  init(appearance: KeyboardAppearance, actionHandler: KeyboardActionHandler, keyboardContext: KeyboardContext, rimeContext: RimeContext) {
    self.appearance = appearance
    self.actionHandler = actionHandler
    self.keyboardContext = keyboardContext
    self.rimeContext = rimeContext
    // KeyboardToolbarView 为 candidateBarStyle 样式根节点, 这里生成一次，减少计算次数
    self.style = appearance.candidateBarStyle
    self.userInterfaceStyle = keyboardContext.colorScheme

    super.init(frame: .zero)

    setupSubview()
    addSubview(candidateBarView)
    candidateBarView.fillSuperview()
    updateCandidateVisibility(inputKeys: rimeContext.userInputKey)
    combine()
  }

  func setupSubview() {
    constructViewHierarchy()
    activateViewConstraints()
    setupAppearance()
  }

  override func layoutSubviews() {
    super.layoutSubviews()

    if userInterfaceStyle != keyboardContext.colorScheme {
      userInterfaceStyle = keyboardContext.colorScheme
      setupAppearance()
      candidateBarView.setStyle(self.style)
    }
  }

  override func constructViewHierarchy() {
    addSubview(commonFunctionBar)
    commonFunctionBar.fillSuperview()
    commonFunctionBar.addSubview(controls)
    controls.translatesAutoresizingMaskIntoConstraints = false
    controls.alignment = .center
    controls.spacing = KeyboardSurfaceStyle.spacing

    for control in Self.controls(functions: keyboardContext.displaySettingsButton,
                                 app: keyboardContext.displayAppIconButton,
                                 dismiss: keyboardContext.displayKeyboardDismissButton) {
      let button: KeyboardSurfaceButton
      switch control {
      case .functions: button = .init(symbol: "square.grid.2x2", label: "功能", accentIcon: false)
      case .voice: button = .init("点击说话", symbol: "mic.fill", label: "点击说话", shape: .capsule,
                                  maximumFontSize: KeyboardSurfaceStyle.toolbarTitleLimit)
      case .ai: button = .init(symbol: "sparkles", label: "AI", accentIcon: false)
      case .clipboard: button = .init(symbol: "doc.on.clipboard", label: "剪贴板", accentIcon: false)
      case .app: button = .init(symbol: "r.circle", label: "打开主应用", accentIcon: false)
      case .dismiss: button = .init(symbol: "chevron.down", label: "收起键盘", accentIcon: false)
      }
      button.accessibilityIdentifier = control.rawValue
      button.addAction(UIAction { [weak self] _ in self?.activate(control) }, for: .touchUpInside)
      controls.addArrangedSubview(button)
      if control != .voice {
        button.widthAnchor.constraint(equalToConstant: KeyboardSurfaceStyle.minimumWidth).isActive = true
      }
      // Respect explicitly configured toolbar heights below the default.
      let height = button.heightAnchor.constraint(lessThanOrEqualTo: commonFunctionBar.heightAnchor)
      height.priority = .defaultHigh
      height.isActive = true
    }
  }

  override func activateViewConstraints() {
    let inset = KeyboardSurfaceStyle.spacing / 2
    NSLayoutConstraint.activate([
      controls.leadingAnchor.constraint(equalTo: commonFunctionBar.leadingAnchor, constant: inset),
      controls.trailingAnchor.constraint(equalTo: commonFunctionBar.trailingAnchor, constant: -inset),
      controls.topAnchor.constraint(equalTo: commonFunctionBar.topAnchor),
      controls.bottomAnchor.constraint(equalTo: commonFunctionBar.bottomAnchor),
    ])
  }

  override func setupAppearance() {
    style = appearance.candidateBarStyle
    let palette = KeyboardSurfaceStyle(theme: (appearance as? StandardKeyboardAppearance)?.hamsterColor())
    for case let button as KeyboardSurfaceButton in controls.arrangedSubviews {
      button.palette = palette
    }
    associationBar?.palette = palette
    associationBar?.font = style.candidateTextFont
  }

  /// Takes the place of the voice, AI and clipboard buttons, leaving the ones at both ends.
  func showAssociations(_ suggestions: [String]) {
    guard !suggestions.isEmpty || associationBar?.isHidden == false else { return }
    let bar = associationBar ?? makeAssociationBar()
    bar.show(suggestions)
    bar.isHidden = suggestions.isEmpty
    for case let button as KeyboardSurfaceButton in controls.arrangedSubviews {
      let stays = [Control.functions, .dismiss].map(\.rawValue).contains(button.accessibilityIdentifier ?? "")
      button.isHidden = !stays && !suggestions.isEmpty
    }
  }

  private func makeAssociationBar() -> KeyboardAssociationBar {
    let bar = KeyboardAssociationBar()
    bar.onSelect = { [weak self] in self?.onAssociation?($0) }
    bar.onClose = { [weak self] in self?.onCloseAssociations?() }
    let hasFunctions = (controls.arrangedSubviews.first?.accessibilityIdentifier == Control.functions.rawValue)
    controls.insertArrangedSubview(bar, at: hasFunctions ? 1 : 0)
    bar.heightAnchor.constraint(equalTo: controls.heightAnchor).isActive = true
    associationBar = bar
    bar.palette = KeyboardSurfaceStyle(theme: (appearance as? StandardKeyboardAppearance)?.hamsterColor())
    bar.font = style.candidateTextFont
    return bar
  }

  func combine() {
    rimeContext.userInputKeyPublished
      .receive(on: DispatchQueue.main)
      .sink { [weak self] in self?.updateCandidateVisibility(inputKeys: $0) }
      .store(in: &subscriptions)
  }

  private func updateCandidateVisibility(inputKeys: String) {
    commonFunctionBar.isHidden = !inputKeys.isEmpty
    candidateBarView.isHidden = inputKeys.isEmpty

    guard !inputKeys.isEmpty, !keyboardContext.enableEmbeddedInputMode else { return }
    candidateBarView.phoneticLabel.text = keyboardContext.keyboardType.isChineseNineGrid ? rimeContext.t9UserInputKey : inputKeys
  }

  private func activate(_ control: Control) {
    switch control {
    case .functions: onToggleFunctions?()
    case .voice: onVoice?()
    case .ai: onAI?()
    case .clipboard: onClipboard?()
    case .app: actionHandler.handle(.release, on: Self.openSettingsAction)
    case .dismiss: actionHandler.handle(.release, on: .dismissKeyboard)
    }
  }
}
