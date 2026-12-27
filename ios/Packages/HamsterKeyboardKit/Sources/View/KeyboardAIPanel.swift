import HamsterKit
import UIKit
import UniformTypeIdentifiers

@MainActor
final class KeyboardAIPanel: UIView {
  private let access: () -> KeyboardAIAccess
  private let readSource: (AIAction) -> KeyboardAISource?
  private let history: () -> [ClipboardHistoryEntry]
  private let isConfigured: () throws -> Bool
  private let perform: @MainActor (AIAction, String) async throws -> [String]
  private let canReplace: (KeyboardAISource) -> Bool
  private let edit: (String, KeyboardAISource?) -> KeyboardAIEditResult
  private let openSettings: () -> Void
  private let onReturn: () -> Void
  private var action: AIAction
  private var source: KeyboardAISource?
  private var results: [String] = []
  private var task: Task<Void, Never>?
  private var requestID: UUID?
  private var message: String?
  private var replaceButton: UIButton?
  private var replacementNote: UILabel?

  private var palette = KeyboardSurfaceStyle()
  private let backButton = KeyboardSurfaceButton("AI", symbol: "arrow.left", label: "返回键盘，AI",
                                                 textStyle: .headline)
  private lazy var actionButtons = AIAction.allCases.map { choice in
    let button = KeyboardSurfaceButton(choice.title, shape: .card)
    button.accessibilityIdentifier = "ai-action-" + choice.rawValue
    button.addAction(UIAction { [weak self] _ in self?.changeAction(to: choice) }, for: .touchUpInside)
    return button
  }
  private lazy var actions: UIStackView = {
    let row = KeyboardSurfaceStyle.stack(actionButtons)
    row.distribution = .fillEqually
    return row
  }()
  private let scroll = UIScrollView()
  private let content = UIStackView()

  init(
    action: AIAction,
    access: @escaping () -> KeyboardAIAccess,
    readSource: @escaping (AIAction) -> KeyboardAISource?,
    history: @escaping () -> [ClipboardHistoryEntry],
    isConfigured: @escaping () throws -> Bool,
    perform: @escaping @MainActor (AIAction, String) async throws -> [String],
    canReplace: @escaping (KeyboardAISource) -> Bool,
    edit: @escaping (String, KeyboardAISource?) -> KeyboardAIEditResult,
    openSettings: @escaping () -> Void,
    onReturn: @escaping () -> Void
  ) {
    self.action = action
    self.access = access
    self.readSource = readSource
    self.history = history
    self.isConfigured = isConfigured
    self.perform = perform
    self.canReplace = canReplace
    self.edit = edit
    self.openSettings = openSettings
    self.onReturn = onReturn
    super.init(frame: .zero)

    translatesAutoresizingMaskIntoConstraints = false
    backButton.accessibilityIdentifier = "ai-return"
    backButton.addAction(UIAction { [weak self] _ in self?.returnFromPanel() }, for: .touchUpInside)
    let header = KeyboardSurfaceStyle.stack([backButton, UIView()])
    header.translatesAutoresizingMaskIntoConstraints = false
    scroll.translatesAutoresizingMaskIntoConstraints = false
    addSubview(header)
    addSubview(scroll)
    content.axis = .vertical
    content.spacing = KeyboardSurfaceStyle.spacing
    KeyboardSurfaceStyle.scroll(scroll, content: content)
    let inset = KeyboardSurfaceStyle.padding
    NSLayoutConstraint.activate([
      header.topAnchor.constraint(equalTo: topAnchor, constant: inset),
      header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
      header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
      scroll.topAnchor.constraint(equalTo: header.bottomAnchor),
      scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
      scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
    refreshSource()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func setStyle(_ style: KeyboardSurfaceStyle) {
    palette = style
    backgroundColor = style.background
    tintColor = style.icon
    backButton.palette = style
    actionButtons.forEach { $0.palette = style }
    for view in content.arrangedSubviews { applyPalette(to: view) }
  }

  private func applyPalette(to view: UIView) {
    if let button = view as? KeyboardSurfaceButton {
      button.palette = palette
    } else if let label = view as? UILabel {
      label.textColor = palette.text
    } else {
      view.subviews.forEach { applyPalette(to: $0) }
    }
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window == nil { discard() }
  }

  func discard() {
    cancel()
    source = nil
    results = []
    message = nil
    clearContent()
  }

  private func returnFromPanel() {
    discard()
    onReturn()
  }

  func updateReplacementAvailability() {
    guard let replaceButton, let replacementNote, let source else { return }
    let valid = access() == .allowed && canReplace(source)
    replaceButton.isEnabled = valid
    replacementNote.isHidden = valid
  }

  private func cancel() {
    requestID = nil
    task?.cancel()
    task = nil
  }

  private func refreshSource() {
    source = access() == .allowed ? readSource(action) : nil
    render()
    scroll.setContentOffset(.zero, animated: false)
  }

  private func changeAction(to choice: AIAction) {
    guard action != choice else { return }
    cancel()
    action = choice
    results = []
    message = nil
    refreshSource()
  }

  @discardableResult
  func startRequest() -> Task<Void, Never>? {
    guard access() == .allowed, task == nil, let source else { return nil }
    // Capturing this exact preview keeps the payload independent of subsequent host changes.
    let text = source.text
    guard text.count <= 6000 else {
      message = AIError.inputTooLong.message
      render()
      return nil
    }
    let action = self.action
    let id = UUID()
    let perform = self.perform
    requestID = id
    results = []
    message = nil
    let request = Task { @MainActor [weak self] in
      guard !Task.isCancelled, self?.requestID == id else { return }
      guard self?.access() == .allowed else {
        self?.returnFromPanel()
        return
      }
      do {
        let result = try await perform(action, text)
        guard !Task.isCancelled, let self, self.requestID == id else { return }
        guard self.access() == .allowed else {
          self.returnFromPanel()
          return
        }
        self.finish(result: result)
      } catch {
        guard !Task.isCancelled, let self, self.requestID == id else { return }
        guard self.access() == .allowed else {
          self.returnFromPanel()
          return
        }
        self.message = (error as? AIError)?.message ?? "请求已取消。"
        self.finish(result: [])
      }
    }
    task = request
    render()
    return request
  }

  private func finish(result: [String]) {
    task = nil
    requestID = nil
    results = result
    render(revealResult: true)
  }

  private func apply(_ text: String, source: KeyboardAISource?) {
    guard access() == .allowed else {
      onReturn()
      return
    }
    switch edit(text, source) {
    case .applied:
      onReturn()
    case .sourceChanged:
      updateReplacementAvailability()
    case .selectionActive:
      message = "请先取消文字选中，再插入。"
      render(revealResult: true)
    case .unavailable:
      onReturn()
    }
  }

  private func copyResult(_ text: String) {
    guard access() == .allowed else {
      onReturn()
      return
    }
    UIPasteboard.general.setItems([[
      UTType.utf8PlainText.identifier: text,
      ClipboardHistoryStore.transientPasteboardType: Data(),
    ]], options: [.localOnly: true])
    message = "已复制"
    render(revealResult: true)
  }

  private func clearContent() {
    replaceButton = nil
    replacementNote = nil
    for view in content.arrangedSubviews {
      content.removeArrangedSubview(view)
      view.removeFromSuperview()
    }
  }

  private func render(revealResult: Bool = false) {
    clearContent()
    content.addArrangedSubview(actions)
    let accessError = access().message
    for (choice, button) in zip(AIAction.allCases, actionButtons) {
      button.isEnabled = accessError == nil
      button.isSelected = choice == action
      button.accessibilityTraits = choice == action ? [.button, .selected] : .button
    }
    if let accessError {
      content.addArrangedSubview(label(accessError))
      return
    }

    var configured = false
    var configurationError: String?
    do {
      configured = try isConfigured()
      if !configured { configurationError = AIError.notConfigured.message }
    } catch {
      configurationError = (error as? AIError)?.message ?? AIError.settingsUnavailable.message
    }
    if let configurationError, task == nil, results.isEmpty {
      content.addArrangedSubview(label(configurationError))
      content.addArrangedSubview(button("打开 MyIME 设置") { $0.openSettings() })
    }

    guard let source else {
      if action == .reply {
        let entries = history()
        content.addArrangedSubview(label(entries.isEmpty ? "请先复制对方的消息，或在输入框选中文字。"
                                                        : "选择要回复的消息"))
        for entry in entries {
          content.addArrangedSubview(button(entry.preview, multiline: true) { panel in
            panel.source = .clipboard(entry.text)
            panel.message = nil
            panel.render()
            panel.scroll.setContentOffset(.zero, animated: false)
          })
        }
      } else {
        content.addArrangedSubview(label("请选中文字，或在光标前输入要处理的文字。"))
      }
      return
    }

    content.addArrangedSubview(label("将发送 · " + source.caption))
    content.addArrangedSubview(label(source.text, style: .body))
    if case .clipboard = source, task == nil {
      content.addArrangedSubview(button("重选消息") { panel in
        panel.source = nil
        panel.results = []
        panel.message = nil
        panel.refreshSource()
      })
    }

    let feedback = UIStackView()
    feedback.axis = .vertical
    feedback.spacing = KeyboardSurfaceStyle.spacing
    content.addArrangedSubview(feedback)

    if task != nil {
      let spinner = UIActivityIndicatorView(style: .medium)
      spinner.startAnimating()
      feedback.addArrangedSubview(UIStackView(arrangedSubviews: [
        spinner, label("正在生成…"), button("取消") { panel in
          panel.cancel()
          panel.message = "已取消"
          panel.render(revealResult: true)
        },
      ]))
    } else if results.isEmpty {
      if source.text.count > 6000 {
        feedback.addArrangedSubview(label(AIError.inputTooLong.message))
      } else if configured {
        let start = button("开始" + action.title) { $0.startRequest() }
        start.isEnabled = !source.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        feedback.addArrangedSubview(start)
      }
    } else if action == .reply {
      feedback.addArrangedSubview(label("点选一条回复插入"))
      for result in results {
        feedback.addArrangedSubview(button(result, multiline: true) { $0.apply(result, source: nil) })
      }
    } else if let result = results.first {
      feedback.addArrangedSubview(label("结果预览"))
      feedback.addArrangedSubview(label(result, style: .body))
      let replace = button("替换") { $0.apply(result, source: source) }
      let row = UIStackView(arrangedSubviews: [
        replace, button("插入") { $0.apply(result, source: nil) },
        button("复制") { $0.copyResult(result) }, button("重新生成") { $0.startRequest() },
      ])
      row.distribution = .fillEqually
      row.spacing = KeyboardSurfaceStyle.spacing
      feedback.addArrangedSubview(row)
      let note = label("原文或选区已变化，无法安全替换。可以插入或复制。")
      feedback.addArrangedSubview(note)
      replaceButton = replace
      replacementNote = note
      updateReplacementAvailability()
    }
    if let message { feedback.addArrangedSubview(label(message)) }
    if revealResult || task != nil {
      layoutIfNeeded()
      let top = feedback.convert(feedback.bounds, to: content).minY
      let maxOffset = max(0, scroll.contentSize.height - scroll.bounds.height)
      scroll.setContentOffset(CGPoint(x: 0, y: min(maxOffset, top)), animated: false)
    }
  }

  private func label(_ text: String, style: UIFont.TextStyle = .footnote) -> UILabel {
    let view = KeyboardSurfaceStyle.label(text, style: style)
    view.textColor = palette.text
    return view
  }

  private func button(_ title: String, multiline: Bool = false,
                      _ action: @escaping (KeyboardAIPanel) -> Void) -> UIButton {
    let button = KeyboardSurfaceButton(title, shape: .card)
    button.palette = palette
    if multiline { button.contentHorizontalAlignment = .leading }
    button.addAction(UIAction { [weak self] _ in
      if let self { action(self) }
    }, for: .touchUpInside)
    return button
  }
}
