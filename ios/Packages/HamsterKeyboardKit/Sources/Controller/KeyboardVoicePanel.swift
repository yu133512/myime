import UIKit

@MainActor
final class KeyboardVoicePanel: UIView {
  var cancel: (() -> Void)?
  var finish: ((Bool) -> Void)?
  var backspace: (() -> Void)?
  var retry: (() -> Void)?
  var sendsTextToAI = false {
    didSet { privacy.text = sendsTextToAI ? "录音只在本机识别，文字会发给 AI 整理" : "只在本机识别，不上传" }
  }

  private let title = KeyboardSurfaceStyle.label(style: .headline)
  private let transcript = KeyboardSurfaceStyle.label(style: .body)
  private let privacy = KeyboardSurfaceStyle.label("只在本机识别，不上传", style: .footnote)
  private let waveform = UIStackView()
  private let bars = KeyboardSurfaceStyle.waveformShape.map { _ in UIView() }
  private var heights: [NSLayoutConstraint] = []
  private lazy var cancelButton = button("取消") { [weak self] in self?.cancel?() }
  private lazy var keyboardButton = button(symbol: "keyboard", label: "返回键盘") { [weak self] in self?.cancel?() }
  private lazy var doneButton = button("说完了", shape: .primary, textStyle: .title3) { [weak self] in
    guard let self else { return }
    if failed { retry?() } else { finish?(false) }
  }
  private lazy var sendButton = button("发送", shape: .function) { [weak self] in self?.finish?(true) }
  private lazy var deleteButton = button(symbol: "delete.left", label: "退格", shape: .function) { [weak self] in
    self?.backspace?()
  }
  private var failed = false
  private var fallbackText = ""
  private var transcriptWidth: CGFloat = 0
  private var displayedFallback = ""

  init(style: KeyboardSurfaceStyle = .init()) {
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    accessibilityViewIsModal = true
    title.textAlignment = .center
    transcript.numberOfLines = 2
    transcript.textAlignment = .center
    transcript.lineBreakMode = .byCharWrapping
    transcript.accessibilityLabel = "语音识别内容"
    privacy.textAlignment = .center
    let header = KeyboardSurfaceStyle.stack([cancelButton, title, keyboardButton])
    header.alignment = .center
    cancelButton.widthAnchor.constraint(equalTo: keyboardButton.widthAnchor).isActive = true
    // Below the 44-point minimum width, which a required priority would override.
    keyboardButton.setContentHuggingPriority(.init(600), for: .horizontal)

    waveform.alignment = .center
    waveform.spacing = KeyboardSurfaceStyle.waveformBar
    waveform.translatesAutoresizingMaskIntoConstraints = false
    for bar in bars {
      bar.layer.cornerRadius = KeyboardSurfaceStyle.waveformBar / 2
      waveform.addArrangedSubview(bar)
      bar.widthAnchor.constraint(equalToConstant: KeyboardSurfaceStyle.waveformBar).isActive = true
      let height = bar.heightAnchor.constraint(equalToConstant: KeyboardSurfaceStyle.waveformMinimum)
      height.isActive = true
      heights.append(height)
    }

    let controls = KeyboardSurfaceStyle.stack([deleteButton, doneButton, sendButton])
    deleteButton.widthAnchor.constraint(equalTo: sendButton.widthAnchor).isActive = true
    controls.alignment = .center
    controls.spacing = KeyboardSurfaceStyle.padding
    sendButton.setContentHuggingPriority(.init(600), for: .horizontal)
    // The meter takes the height left by the other rows, so the controls stay at the bottom.
    let meter = UIView()
    meter.addSubview(waveform)
    let compactMeter = meter.heightAnchor.constraint(equalToConstant: KeyboardSurfaceStyle.waveformHeight)
    compactMeter.priority = .fittingSizeLevel
    let stack = KeyboardSurfaceStyle.stack([header, transcript, meter, controls, privacy], axis: .vertical)
    let scroll = UIScrollView()
    scroll.translatesAutoresizingMaskIntoConstraints = false
    addSubview(scroll)
    KeyboardSurfaceStyle.scroll(scroll, content: stack)
    NSLayoutConstraint.activate([
      scroll.topAnchor.constraint(equalTo: topAnchor),
      scroll.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor),
      scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
      stack.heightAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.heightAnchor,
                                    constant: -2 * KeyboardSurfaceStyle.padding),
      meter.heightAnchor.constraint(greaterThanOrEqualToConstant: KeyboardSurfaceStyle.waveformHeight),
      compactMeter,
      waveform.heightAnchor.constraint(equalToConstant: KeyboardSurfaceStyle.waveformHeight),
      waveform.centerXAnchor.constraint(equalTo: meter.centerXAnchor),
      waveform.centerYAnchor.constraint(equalTo: meter.centerYAnchor),
      sendButton.widthAnchor.constraint(greaterThanOrEqualToConstant: KeyboardSurfaceStyle.voiceKeyWidth),
      sendButton.heightAnchor.constraint(greaterThanOrEqualToConstant: KeyboardSurfaceStyle.voiceKeyHeight),
      deleteButton.heightAnchor.constraint(equalTo: sendButton.heightAnchor),
      doneButton.heightAnchor.constraint(greaterThanOrEqualToConstant: KeyboardSurfaceStyle.voiceDoneHeight),
    ])
    setStyle(style)
    render("正在准备麦克风…", text: "", level: 0, canFinish: false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func setStyle(_ style: KeyboardSurfaceStyle) {
    backgroundColor = style.background
    title.textColor = style.text
    transcript.textColor = style.text
    privacy.textColor = style.secondaryText
    bars.forEach { $0.backgroundColor = style.icon }
    [cancelButton, keyboardButton, doneButton, sendButton, deleteButton].forEach { $0.palette = style }
  }

  func render(_ status: String, text: String, level: Double, canFinish: Bool, showsDraft: Bool = false) {
    title.text = status
    let fallback = showsDraft ? "" : text
    if fallbackText != fallback {
      fallbackText = fallback
      transcript.isHidden = fallback.isEmpty
      setNeedsLayout()
    }
    let meter = level.isFinite ? min(1, max(0, level)) : 0
    for (height, envelope) in zip(heights, KeyboardSurfaceStyle.waveformShape) {
      height.constant = KeyboardSurfaceStyle.waveformMinimum +
        (KeyboardSurfaceStyle.waveformHeight - KeyboardSurfaceStyle.waveformMinimum) * CGFloat(meter * envelope)
    }
    doneButton.isEnabled = canFinish
    sendButton.isEnabled = canFinish
    deleteButton.isEnabled = canFinish && !text.isEmpty
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    updateTranscript()
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    transcriptWidth = 0
    setNeedsLayout()
  }

  private func updateTranscript() {
    // Use the panel width so an initially empty label also lays out the first update.
    let width = bounds.width - 2 * KeyboardSurfaceStyle.padding
    guard width > 0, width != transcriptWidth || displayedFallback != fallbackText else { return }
    transcriptWidth = width
    displayedFallback = fallbackText
    transcript.accessibilityValue = fallbackText
    let storage = NSTextStorage(string: fallbackText, attributes: [.font: transcript.font ?? UIFont.preferredFont(forTextStyle: .body)])
    let layout = NSLayoutManager()
    storage.addLayoutManager(layout)
    let container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
    container.lineFragmentPadding = 0
    container.lineBreakMode = .byCharWrapping
    layout.addTextContainer(container)
    var lines: [NSRange] = []
    layout.enumerateLineFragments(forGlyphRange: layout.glyphRange(for: container)) { _, _, _, range, _ in
      lines.append(range)
    }
    guard let first = lines.suffix(2).first else {
      transcript.text = nil
      return
    }
    let start = layout.characterRange(forGlyphRange: first, actualGlyphRange: nil).location
    transcript.text = (fallbackText as NSString).substring(from: start)
  }

  func showRefining(_ text: String, showsDraft: Bool) {
    render("AI 整理中…", text: text, level: 0, canFinish: false, showsDraft: showsDraft)
    doneButton.caption = "用原文"
    doneButton.accessibilityLabel = "用原文"
    doneButton.isEnabled = true
  }

  func showFailure(_ message: String) {
    failed = true
    render(message, text: "", level: 0, canFinish: false)
    doneButton.caption = "重说"
    doneButton.accessibilityLabel = "重说"
    doneButton.isEnabled = true
  }

  private func button(_ title: String? = nil, symbol: String? = nil, label: String? = nil,
                      shape: KeyboardSurfaceButton.Shape = .plain, textStyle: UIFont.TextStyle = .subheadline,
                      action: @escaping @MainActor () -> Void) -> KeyboardSurfaceButton {
    let button = KeyboardSurfaceButton(title, symbol: symbol, label: label, shape: shape, textStyle: textStyle)
    button.addAction(UIAction { _ in action() }, for: .touchUpInside)
    return button
  }
}
