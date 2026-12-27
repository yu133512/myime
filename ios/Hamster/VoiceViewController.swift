import AVFoundation
import Combine
import HamsteriOS
import HamsterKit
import UIKit
import UniformTypeIdentifiers
import VoiceKit

final class VoiceViewController: UITableViewController, VoicePageRouting {
  init() {
    super.init(style: .insetGrouped)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  private enum Phase { case idle, starting, recording, finishing, result, denied, failed }

  private let store = VoiceTransferStore()
  private let service = BackgroundVoiceService.shared
  private let diagnostics = UILabel()
  private var tryStandby = false
  private var request: UUID?
  private var run = UUID()
  private var work: Task<Void, Never>?
  private var limit: Task<Void, Never>?
  private var phase = Phase.idle
  private var visible = false
  private var autoStart = false
  private var openedFromKeyboard = false
  /// Recognized text that AI is still cleaning up.
  private var unrefined: String?
  private var subscriptions = Set<AnyCancellable>()

  private let status = UILabel()
  private let transcript = UITextView()
  private lazy var finishButton = button("完成", action: #selector(finish))
  private lazy var cancelButton = button("取消", action: #selector(cancel))
  private lazy var restartButton = button("开始录音", action: #selector(start))
  private lazy var copyButton = button("复制", action: #selector(copyResult))
  private lazy var standbyButton = button("待命时长", action: #selector(standbySettings))
  private let refinementToggle = UISwitch()
  private lazy var refinementRow: UIView = {
    let label = UILabel()
    label.text = "说完用 AI 整理"
    label.font = .preferredFont(forTextStyle: .body)
    label.adjustsFontForContentSizeCategory = true
    label.numberOfLines = 0
    let toggle = refinementToggle
    toggle.isOn = VoiceRefinement.isEnabled
    toggle.accessibilityLabel = label.text
    toggle.addAction(UIAction { [weak toggle] _ in
      if let toggle { VoiceRefinement.isEnabled = toggle.isOn }
    }, for: .valueChanged)
    toggle.setContentHuggingPriority(.required, for: .horizontal)
    toggle.setContentCompressionResistancePriority(.required, for: .horizontal)
    let row = UIStackView(arrangedSubviews: [label, toggle])
    row.alignment = .center
    row.spacing = 12
    return row
  }()
  private lazy var diagnosticsButton = button("复制诊断信息", action: #selector(copyDiagnostics))
  private lazy var settingsButton = button("去设置开启麦克风", action: #selector(openSettings))

  override func viewDidLoad() {
    super.viewDidLoad()
    title = "语音输入"
    tableView.rowHeight = UITableView.automaticDimension
    status.numberOfLines = 0
    status.adjustsFontForContentSizeCategory = true
    transcript.font = .preferredFont(forTextStyle: .body)
    transcript.adjustsFontForContentSizeCategory = true
    transcript.backgroundColor = .clear
    transcript.isEditable = false
    transcript.isSelectable = false
    transcript.accessibilityLabel = "识别结果"
    transcript.heightAnchor.constraint(greaterThanOrEqualToConstant: 112).isActive = true
    diagnostics.numberOfLines = 0
    diagnostics.font = .preferredFont(forTextStyle: .footnote)
    diagnostics.adjustsFontForContentSizeCategory = true
    diagnostics.textColor = .secondaryLabel

    observe(UIScene.didActivateNotification) { [weak self] _ in
      self?.updateDiagnostics()
      self?.startWhenActive()
    }
    observe(UIScene.didEnterBackgroundNotification) { [weak self] _ in
      self?.stopIfActive("录音已停止，点“重说”可重新录音。")
    }
    update(.idle, message: "点“开始录音”进行本机语音识别。")
  }

  private var sections: [[UIView]] {
    [
      [status, transcript],
      [cancelButton, restartButton, finishButton, copyButton, settingsButton].filter { !$0.isHidden },
      [refinementRow],
      [standbyButton, diagnostics, diagnosticsButton],
    ]
  }

  override func numberOfSections(in tableView: UITableView) -> Int { sections.count }

  override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    sections[section].count
  }

  override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
    switch section {
    case 2: return "说完后，把识别出的文字发给你在「AI 助手」里填写的接口，改正错字、补上标点。录音不会上传。没有配置 AI 时不生效；出错或超过 8 秒时保留原文。"
    case 3: return "录音只在本机识别。后台直接启动不可用时，可使用待命。"
    default: return nil
    }
  }

  override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
    cell.selectionStyle = .none
    let row = sections[indexPath.section][indexPath.row]
    row.translatesAutoresizingMaskIntoConstraints = false
    cell.contentView.addSubview(row)
    let margins = cell.contentView.layoutMarginsGuide
    NSLayoutConstraint.activate([
      row.topAnchor.constraint(equalTo: margins.topAnchor),
      row.bottomAnchor.constraint(equalTo: margins.bottomAnchor),
      row.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
      row.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
    ])
    return cell
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    // The AI settings have the same switch.
    refinementToggle.isOn = VoiceRefinement.isEnabled
    visible = true
    startWhenActive()
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    visible = false
    autoStart = false
    stopIfActive("录音已停止，点“重说”可重新录音。")
    clearRequest()
  }

  func openVoice(fromKeyboard: Bool, standby: Bool) {
    let opening = store.opening(fromLink: fromKeyboard, standby: standby)
    if request != opening.request { clearRequest() }
    abortRecording()
    request = opening.request
    openedFromKeyboard = opening.record
    autoStart = opening.record
    tryStandby = opening.standby
    loadViewIfNeeded()
    transcript.text = ""
    update(.idle, message: "点“开始录音”进行本机语音识别。")
    startWhenActive()
  }

  private func startWhenActive() {
    guard autoStart, visible, view.window?.windowScene?.activationState == .foregroundActive else { return }
    start()
  }

  @objc private func start() {
    guard visible else { return }
    autoStart = false
    abortRecording()
    let standby = tryStandby
    transcript.text = ""
    update(.starting, message: "正在准备录音…")
    let id = run
    work = Task { [weak self] in
      guard let self else { return }
      let allowed = await VoiceRecorder.requestPermission()
      guard self.run == id else { return }
      guard allowed else {
        try? self.service.store.record(failure: .init("audio.permission", 1, "需要麦克风权限才能录音。"))
        self.update(.denied, message: "需要麦克风权限才能录音。")
        return
      }
      self.tryStandby = false
      if standby, self.service.enterStandby() {
        self.clearRequest()
        self.update(.idle, message: "语音已待命。请切回原来的 App，再点一次“点击说话”。")
        return
      }
      do {
        try await self.service.startForeground(id, onStarted: {
          self.update(.recording, message: "正在录音，最长 60 秒。")
          self.limit = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { return }
            self?.finish()
          }
        }, onPartial: { [weak self] text in
          guard let self, self.run == id, self.phase == .recording else { return }
          self.transcript.text = text
          let end = (text as NSString).length
          self.transcript.scrollRangeToVisible(NSRange(location: end, length: 0))
        }, onError: { [weak self] message in
          self?.stopIfActive(message)
        })
      } catch {
        guard self.run == id else { return }
        self.stopIfActive("语音识别或麦克风暂不可用，请重试。")
      }
    }
  }

  @objc private func finish() {
    guard phase == .recording else { return }
    limit?.cancel()
    limit = nil
    update(.finishing, message: "正在完成识别…")
    let id = run
    work = Task { [weak self] in
      guard let self else { return }
      do {
        let text = try await self.service.finishForeground(id)
        guard self.run == id else { return }
        self.transcript.text = text
        guard !text.isEmpty else {
          self.update(.failed, message: "没有识别到文字，请重说。")
          return
        }
        guard VoiceRefinement.isAvailable else {
          self.deliver(text)
          return
        }
        self.unrefined = text
        self.update(.finishing, message: "AI 正在整理，请稍候…")
        let refined = await VoiceRefinement.refine(text)
        guard self.run == id, self.unrefined != nil else { return }
        self.deliver(refined ?? text)
      } catch {
        guard self.run == id else { return }
        self.stopIfActive("录音处理失败，请重说。")
      }
    }
  }

  private func deliver(_ text: String) {
    unrefined = nil
    transcript.text = text
    var message = openedFromKeyboard ? "语音请求已失效，请复制识别结果。" : "识别完成"
    if let request {
      if (try? store.publish(text, for: request)) == true {
        self.request = nil
        message = "请切回原来的 App，文字会自动填入。"
      } else {
        clearRequest()
        message = "无法自动填入，请复制识别结果。"
      }
    }
    update(.result, message: message)
  }

  @objc private func cancel() {
    abortRecording()
    clearRequest()
    transcript.text = ""
    update(.failed, message: "已取消录音。")
  }

  @objc private func copyResult() {
    guard phase == .result, let text = transcript.text, !text.isEmpty else { return }
    UIPasteboard.general.setItems([[
      UTType.utf8PlainText.identifier: text,
      ClipboardHistoryStore.transientPasteboardType: Data(),
    ]], options: [.localOnly: true])
    copyButton.configuration?.title = "已复制"
  }

  @objc private func openSettings() {
    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
    UIApplication.shared.open(url)
  }

  private func clearRequest() {
    if let request { try? store.cancel(request) }
    request = nil
  }

  private func abortRecording() {
    service.cancelForeground(run)
    run = UUID()
    unrefined = nil
    work?.cancel()
    work = nil
    limit?.cancel()
    limit = nil
  }

  private func stopIfActive(_ message: String) {
    // Leaving during the cleanup keeps the spoken text.
    if let unrefined {
      work?.cancel()
      deliver(unrefined)
      return
    }
    guard phase == .starting || phase == .recording || phase == .finishing else { return }
    abortRecording()
    transcript.text = ""
    update(.failed, message: message)
  }

  private func update(_ phase: Phase, message: String) {
    self.phase = phase
    updateDiagnostics()
    status.text = message
    let waiting = service.onStandby && message.contains("请切回原来的 App，再点一次")
    status.font = .preferredFont(forTextStyle: waiting ? .headline : .subheadline)
    status.textColor = waiting ? .label : .secondaryLabel
    finishButton.isHidden = phase != .recording
    cancelButton.isHidden = phase != .starting && phase != .recording && phase != .finishing
      && !(request != nil && (phase == .failed || phase == .denied))
    restartButton.isHidden = phase == .starting || phase == .finishing || phase == .result
    restartButton.configuration?.title = phase == .idle ? "开始录音" : "重说"
    settingsButton.isHidden = phase != .denied
    copyButton.isHidden = phase != .result
    copyButton.configuration?.title = "复制"
    tableView.reloadData()
  }

  @objc private func standbySettings() {
    let menu = UIAlertController(title: "待命时长", message: "仅在后台直接启动不可用时使用。待命期间麦克风保持开启，声音会直接丢弃。", preferredStyle: .actionSheet)
    for option in BackgroundVoiceService.Standby.allCases {
      menu.addAction(UIAlertAction(title: option.title, style: .default) { [weak self] _ in
        self?.service.preference = option
        self?.updateDiagnostics()
      })
    }
    menu.addAction(UIAlertAction(title: "取消", style: .cancel))
    menu.popoverPresentationController?.sourceView = standbyButton
    menu.popoverPresentationController?.sourceRect = standbyButton.bounds
    present(menu, animated: true)
  }

  private func updateDiagnostics() {
    let details = try? service.store.diagnostics()
    let level = details?.level.map { String($0.rawValue) } ?? "尚未确认"
    let failure = details?.lastFailure.map { "\($0.step)（\($0.code)）" } ?? "无"
    let permission = VoiceRecorder.hasPermission ? "已授权" : "未授权"
    let standby = service.onStandby ? "待命中" : "未待命"
    diagnostics.text = "语音状态 · 最近级别 \(level) · \(standby)\n上次失败 \(failure)\n麦克风 \(permission)"
    standbyButton.configuration?.title = "待命 · \(service.preference.title)"
  }

  @objc private func copyDiagnostics() {
    updateDiagnostics()
    guard let text = diagnostics.text else { return }
    UIPasteboard.general.setItems([[
      UTType.utf8PlainText.identifier: text,
      ClipboardHistoryStore.transientPasteboardType: Data(),
    ]], options: [.localOnly: true])
  }

  private func button(_ title: String, action: Selector) -> UIButton {
    var configuration = UIButton.Configuration.plain()
    configuration.title = title
    configuration.titleAlignment = .leading
    configuration.contentInsets = .zero
    let button = UIButton(configuration: configuration, primaryAction: nil)
    button.contentHorizontalAlignment = .leading
    button.titleLabel?.adjustsFontForContentSizeCategory = true
    button.heightAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
    button.addTarget(self, action: action, for: .touchUpInside)
    return button
  }

  private func observe(_ name: Notification.Name, _ handler: @escaping (Notification) -> Void) {
    NotificationCenter.default.publisher(for: name)
      .receive(on: DispatchQueue.main)
      .sink(receiveValue: handler)
      .store(in: &subscriptions)
  }
}
