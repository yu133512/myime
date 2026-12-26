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

  private let backButton = UIButton(type: .system)
  private let actions = UISegmentedControl(items: AIAction.allCases.map(\.title))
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
    var back = UIButton.Configuration.plain()
    back.image = UIImage(systemName: "chevron.left")
    back.imagePadding = 4
    back.title = "返回"
    backButton.configuration = back
    backButton.addAction(UIAction { [weak self] _ in self?.returnFromPanel() }, for: .touchUpInside)
    actions.selectedSegmentIndex = AIAction.allCases.firstIndex(of: action) ?? 0
    actions.addAction(UIAction { [weak self] _ in self?.changeAction() }, for: .valueChanged)
    let header = UIStackView(arrangedSubviews: [backButton, actions])
    header.spacing = 6
    backButton.setContentHuggingPriority(.required, for: .horizontal)
    backButton.setContentCompressionResistancePriority(.required, for: .horizontal)

    content.axis = .vertical
    content.spacing = 6
    scroll.alwaysBounceVertical = false
    scroll.addSubview(content)
    for subview in [header, scroll] {
      subview.translatesAutoresizingMaskIntoConstraints = false
      addSubview(subview)
    }
    content.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      header.topAnchor.constraint(equalTo: topAnchor, constant: 4),
      header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
      header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
      scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 4),
      scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
      scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
      content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 3),
      content.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 6),
      content.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -6),
      content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -4),
      content.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -12),
    ])
    refreshSource()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func setStyle(_ style: CandidateBarStyle) {
    tintColor = style.toolbarButtonFrontColor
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

  private func changeAction() {
    let index = actions.selectedSegmentIndex
    guard AIAction.allCases.indices.contains(index) else { return }
    cancel()
    action = AIAction.allCases[index]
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
    let accessError = access().message
    actions.isEnabled = accessError == nil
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
    feedback.spacing = 5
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
      row.spacing = 3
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
    let view = UILabel()
    view.text = text
    view.font = .preferredFont(forTextStyle: style)
    view.adjustsFontForContentSizeCategory = true
    view.textColor = .label
    view.numberOfLines = 0
    return view
  }

  private func button(_ title: String, multiline: Bool = false,
                      _ action: @escaping (KeyboardAIPanel) -> Void) -> UIButton {
    let button = UIButton(type: .system)
    var configuration = UIButton.Configuration.tinted()
    configuration.title = title
    configuration.titleAlignment = multiline ? .leading : .center
    configuration.contentInsets = .init(top: 6, leading: 4, bottom: 6, trailing: 4)
    button.configuration = configuration
    if multiline {
      button.contentHorizontalAlignment = .leading
      button.titleLabel?.numberOfLines = 0
      button.titleLabel?.lineBreakMode = .byWordWrapping
    }
    button.addAction(UIAction { [weak self] _ in
      if let self { action(self) }
    }, for: .touchUpInside)
    return button
  }
}
