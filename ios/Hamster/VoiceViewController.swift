import AVFoundation
import Combine
import HamsteriOS
import HamsterKit
import UIKit
import UniformTypeIdentifiers
import VoiceKit

final class VoiceViewController: UIViewController, VoicePageRouting {
  private enum Phase { case idle, starting, recording, finishing, result, denied, failed }

  private let store = VoiceTransferStore()
  private let recorder = VoiceRecorder()
  private var request: UUID?
  private var run = UUID()
  private var work: Task<Void, Never>?
  private var limit: Task<Void, Never>?
  private var phase = Phase.idle
  private var visible = false
  private var autoStart = false
  private var openedFromKeyboard = false
  private var subscriptions = Set<AnyCancellable>()

  private let status = UILabel()
  private let transcript = UITextView()
  private lazy var finishButton = button("完成", action: #selector(finish))
  private lazy var cancelButton = button("取消", action: #selector(cancel))
  private lazy var restartButton = button("开始录音", action: #selector(start))
  private lazy var copyButton = button("复制", action: #selector(copyResult))
  private lazy var settingsButton = button("去设置开启麦克风", action: #selector(openSettings))

  override func viewDidLoad() {
    super.viewDidLoad()
    title = "语音输入"
    view.backgroundColor = .systemBackground
    status.numberOfLines = 0
    status.font = .preferredFont(forTextStyle: .subheadline)
    status.adjustsFontForContentSizeCategory = true
    status.textColor = .secondaryLabel

    transcript.font = .preferredFont(forTextStyle: .body)
    transcript.adjustsFontForContentSizeCategory = true
    transcript.backgroundColor = .secondarySystemBackground
    transcript.layer.cornerRadius = 12
    transcript.textContainerInset = .init(top: 12, left: 12, bottom: 12, right: 12)
    transcript.isEditable = false
    transcript.isSelectable = false
    transcript.accessibilityLabel = "识别结果"

    let controls = UIStackView(arrangedSubviews: [cancelButton, restartButton, finishButton, copyButton])
    controls.distribution = .fillEqually
    controls.spacing = 6
    let stack = UIStackView(arrangedSubviews: [status, transcript, controls, settingsButton])
    stack.axis = .vertical
    stack.spacing = 12
    stack.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
      stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
      stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
      stack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
    ])

    observe(UIScene.didActivateNotification) { [weak self] _ in
      self?.startWhenActive()
    }
    observe(UIScene.didEnterBackgroundNotification) { [weak self] _ in
      self?.stopIfActive("录音已停止，点“重说”可重新录音。")
    }
    observe(AVAudioSession.interruptionNotification) { [weak self] notice in
      guard let raw = notice.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
            AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
      self?.stopIfActive("录音被中断，点“重说”可重新录音。")
    }
    observe(AVAudioSession.routeChangeNotification) { [weak self] notice in
      guard let self, self.phase == .recording,
            let raw = notice.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
            let reason = AVAudioSession.RouteChangeReason(rawValue: raw),
            reason != .categoryChange, reason != .unknown else { return }
      self.stopIfActive("麦克风连接已变化，点“重说”可重新录音。")
    }
    update(.idle, message: "点“开始录音”进行本机语音识别。")
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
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

  func openVoice(fromKeyboard: Bool) {
    let incoming = fromKeyboard ? (try? store.pendingRequest()) : nil
    if request != incoming { clearRequest() }
    abortRecording()
    request = incoming
    openedFromKeyboard = fromKeyboard
    autoStart = fromKeyboard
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
    transcript.text = ""
    update(.starting, message: "正在准备录音…")
    let id = run
    work = Task { [weak self] in
      guard let self else { return }
      let allowed = await VoiceRecorder.requestPermission()
      guard self.run == id else { return }
      guard allowed else {
        self.update(.denied, message: "需要麦克风权限才能录音。")
        return
      }
      do {
        try await self.recorder.start(onPartial: { [weak self] text in
          guard let self, self.run == id, self.phase == .recording else { return }
          self.transcript.text = text
          let end = (text as NSString).length
          self.transcript.scrollRangeToVisible(NSRange(location: end, length: 0))
        }, onError: { [weak self] in
          self?.stopIfActive("录音失败，请重说。")
        })
        guard self.run == id else { return }
        self.update(.recording, message: "正在录音，最长 60 秒。")
        self.limit = Task { [weak self] in
          do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { return }
          self?.finish()
        }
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
        let text = try await self.recorder.finish()
        guard self.run == id else { return }
        self.transcript.text = text
        guard !text.isEmpty else {
          self.update(.failed, message: "没有识别到文字，请重说。")
          return
        }
        var message = self.openedFromKeyboard ? "语音请求已失效，请复制识别结果。" : "识别完成"
        if let request = self.request {
          if (try? self.store.publish(text, for: request)) == true {
            self.request = nil
            message = "请切回原来的 App，文字会自动填入。"
          } else {
            self.clearRequest()
            message = "无法自动填入，请复制识别结果。"
          }
        }
        self.update(.result, message: message)
      } catch {
        guard self.run == id else { return }
        self.stopIfActive("录音处理失败，请重说。")
      }
    }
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
    run = UUID()
    work?.cancel()
    work = nil
    limit?.cancel()
    limit = nil
    recorder.cancel()
  }

  private func stopIfActive(_ message: String) {
    guard phase == .starting || phase == .recording || phase == .finishing else { return }
    abortRecording()
    transcript.text = ""
    update(.failed, message: message)
  }

  private func update(_ phase: Phase, message: String) {
    self.phase = phase
    status.text = message
    finishButton.isHidden = phase != .recording
    cancelButton.isHidden = phase != .starting && phase != .recording && phase != .finishing
      && !(request != nil && (phase == .failed || phase == .denied))
    restartButton.isHidden = phase == .starting || phase == .finishing || phase == .result
    restartButton.configuration?.title = phase == .idle ? "开始录音" : "重说"
    settingsButton.isHidden = phase != .denied
    copyButton.isHidden = phase != .result
    copyButton.configuration?.title = "复制"
  }

  private func button(_ title: String, action: Selector) -> UIButton {
    var configuration = UIButton.Configuration.tinted()
    configuration.title = title
    let button = UIButton(configuration: configuration, primaryAction: nil)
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
