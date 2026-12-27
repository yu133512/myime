import UIKit

@MainActor
final class KeyboardVoicePanel: UIView {
  var cancel: (() -> Void)?
  var finish: ((Bool) -> Void)?
  var backspace: (() -> Void)?

  private let title = UILabel()
  private let transcript = UITextView()
  private let waveform = UIStackView()
  private let bars = (0..<15).map { _ in UIView() }
  private var heights: [NSLayoutConstraint] = []
  private lazy var doneButton = button("说完了") { [weak self] in self?.finish?(false) }
  private lazy var sendButton = button("发送") { [weak self] in self?.finish?(true) }
  private lazy var deleteButton = button("退格") { [weak self] in self?.backspace?() }

  init() {
    super.init(frame: .zero)
    backgroundColor = .systemBackground
    title.font = .preferredFont(forTextStyle: .headline)
    title.textAlignment = .center
    transcript.font = .preferredFont(forTextStyle: .body)
    transcript.backgroundColor = .secondarySystemBackground
    transcript.layer.cornerRadius = 8
    transcript.isEditable = false
    transcript.isSelectable = false
    transcript.accessibilityLabel = "语音识别内容"
    waveform.alignment = .center
    waveform.distribution = .fillEqually
    waveform.spacing = 4
    waveform.isAccessibilityElement = true
    waveform.accessibilityLabel = "麦克风音量"
    for bar in bars {
      bar.backgroundColor = .systemBlue
      bar.layer.cornerRadius = 2
      waveform.addArrangedSubview(bar)
      let height = bar.heightAnchor.constraint(equalToConstant: 4)
      height.isActive = true
      heights.append(height)
    }

    let end = row([deleteButton, doneButton, sendButton])
    let navigation = row([
      button("取消") { [weak self] in self?.cancel?() },
      button("返回键盘") { [weak self] in self?.cancel?() },
    ])
    let stack = UIStackView(arrangedSubviews: [title, waveform, transcript, end, navigation])
    stack.axis = .vertical
    stack.spacing = 6
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
      stack.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -6),
      stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
      waveform.heightAnchor.constraint(equalToConstant: 27),
    ])
    render("正在连接麦克风…", text: "", level: 0, canFinish: false)
  }

  required init?(coder: NSCoder) { return nil }

  func render(_ status: String, text: String, level: Double, canFinish: Bool) {
    if title.text != status { title.text = status }
    if transcript.text != text {
      transcript.text = text
      transcript.scrollRangeToVisible(NSRange(location: (text as NSString).length, length: 0))
    }
    for (index, height) in heights.enumerated() {
      let envelope = 1 - Double(abs(index - 7)) / 10
      height.constant = 3 + 23 * CGFloat(level * envelope)
    }
    waveform.accessibilityValue = "\(Int(level * 100))%"
    doneButton.isEnabled = canFinish
    sendButton.isEnabled = canFinish
    deleteButton.isEnabled = canFinish && !text.isEmpty
  }

  private func row(_ buttons: [UIButton]) -> UIStackView {
    let row = UIStackView(arrangedSubviews: buttons)
    row.distribution = .fillEqually
    row.spacing = 8
    return row
  }

  private func button(_ title: String, action: @escaping @MainActor () -> Void) -> UIButton {
    var config = UIButton.Configuration.tinted()
    config.title = title
    return UIButton(configuration: config, primaryAction: UIAction { _ in action() })
  }
}
