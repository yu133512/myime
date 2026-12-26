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

  private lazy var functionButton = makeButton(symbol: "command", accessibilityLabel: "功能",
                                              action: #selector(toggleFunctions))
  private lazy var voiceButton: UIButton = {
    let button = makeButton(symbol: "mic.fill", accessibilityLabel: "语音输入", action: #selector(openVoice))
    var configuration = UIButton.Configuration.plain()
    configuration.image = UIImage(systemName: "mic.fill")
    configuration.title = "点击说话"
    configuration.imagePadding = 4
    configuration.preferredSymbolConfigurationForImage = .init(font: .systemFont(ofSize: 14))
    configuration.contentInsets = .init(top: 0, leading: 9, bottom: 0, trailing: 9)
    button.configuration = configuration
    return button
  }()
  private lazy var iconButton = makeButton(symbol: "r.circle", accessibilityLabel: "打开主应用",
                                          action: #selector(openHamsterApp))
  private lazy var dismissKeyboardButton = makeButton(symbol: "chevron.down", accessibilityLabel: "收起键盘",
                                                     action: #selector(dismissKeyboard))

  private func makeButton(symbol: String, accessibilityLabel: String, action: Selector) -> UIButton {
    let button = UIButton(type: .custom)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.setImage(UIImage(systemName: symbol), for: .normal)
    button.setPreferredSymbolConfiguration(.init(font: .systemFont(ofSize: 16, weight: .medium)), forImageIn: .normal)
    button.accessibilityLabel = accessibilityLabel
    button.addTarget(self, action: #selector(touchDown(_:)), for: [.touchDown, .touchDragEnter])
    button.addTarget(self, action: action, for: .touchUpInside)
    button.addTarget(self, action: #selector(touchCancel(_:)), for: [.touchCancel, .touchUpOutside, .touchDragExit])
    return button
  }

  private let commonFunctionBar = UIView()
  private let leadingControls = UIStackView()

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

    for case let button as UIButton in leadingControls.arrangedSubviews + commonFunctionBar.subviews {
      button.layer.cornerRadius = button.bounds.height / 2
    }

    if userInterfaceStyle != keyboardContext.colorScheme {
      userInterfaceStyle = keyboardContext.colorScheme
      setupAppearance()
      candidateBarView.setStyle(self.style)
    }
  }

  override func constructViewHierarchy() {
    addSubview(commonFunctionBar)
    commonFunctionBar.fillSuperview()
    commonFunctionBar.addSubview(leadingControls)
    leadingControls.translatesAutoresizingMaskIntoConstraints = false
    leadingControls.alignment = .center
    leadingControls.spacing = 6

    if keyboardContext.displaySettingsButton {
      leadingControls.addArrangedSubview(functionButton)
    }
    leadingControls.addArrangedSubview(voiceButton)
    if keyboardContext.displayAppIconButton {
      leadingControls.addArrangedSubview(iconButton)
    }
    if keyboardContext.displayKeyboardDismissButton {
      commonFunctionBar.addSubview(dismissKeyboardButton)
    }
  }

  override func activateViewConstraints() {
    var constraints = [
      leadingControls.leadingAnchor.constraint(equalTo: commonFunctionBar.leadingAnchor, constant: 3),
      leadingControls.topAnchor.constraint(equalTo: commonFunctionBar.topAnchor),
      leadingControls.bottomAnchor.constraint(equalTo: commonFunctionBar.bottomAnchor),
    ]
    var buttons = leadingControls.arrangedSubviews
    if keyboardContext.displayKeyboardDismissButton {
      buttons.append(dismissKeyboardButton)
      constraints += [
        dismissKeyboardButton.leadingAnchor.constraint(greaterThanOrEqualTo: leadingControls.trailingAnchor, constant: 6),
        dismissKeyboardButton.trailingAnchor.constraint(equalTo: commonFunctionBar.trailingAnchor, constant: -3),
        dismissKeyboardButton.centerYAnchor.constraint(equalTo: commonFunctionBar.centerYAnchor),
      ]
    }

    for button in buttons {
      let diameter = button.heightAnchor.constraint(equalToConstant: 32)
      diameter.priority = .defaultHigh
      constraints += [
        diameter,
        button.heightAnchor.constraint(lessThanOrEqualTo: commonFunctionBar.heightAnchor),
      ]
      if button !== voiceButton {
        constraints.append(button.widthAnchor.constraint(equalTo: button.heightAnchor))
      }
    }

    NSLayoutConstraint.activate(constraints)
  }

  override func setupAppearance() {
    self.style = appearance.candidateBarStyle
    voiceButton.configuration?.baseForegroundColor = style.toolbarButtonFrontColor
    for case let button as UIButton in leadingControls.arrangedSubviews + commonFunctionBar.subviews {
      button.tintColor = style.toolbarButtonFrontColor
      button.backgroundColor = style.toolbarButtonBackgroundColor
    }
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

  @objc private func openVoice(_ button: UIButton) {
    touchCancel(button)
    onVoice?()
  }

  @objc private func toggleFunctions(_ button: UIButton) {
    touchCancel(button)
    onToggleFunctions?()
  }

  @objc private func dismissKeyboard(_ button: UIButton) {
    touchCancel(button)
    actionHandler.handle(.release, on: .dismissKeyboard)
  }

  @objc private func openHamsterApp(_ button: UIButton) {
    touchCancel(button)
    actionHandler.handle(.release, on: Self.openSettingsAction)
  }

  @objc private func touchDown(_ button: UIButton) {
    button.backgroundColor = style.toolbarButtonPressedBackgroundColor
  }

  @objc private func touchCancel(_ button: UIButton) {
    button.backgroundColor = style.toolbarButtonBackgroundColor
  }
}
