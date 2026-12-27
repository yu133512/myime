import Combine
import HamsterKit
import UIKit

@MainActor
final class KeyboardVoiceController {
  private static var preferred = KeyboardVoiceSession.Attempt.background
  private let direct: VoiceSessionStore
  private let transfer = VoiceTransferStore()
  private weak var keyboard: KeyboardInputViewController?
  private var target: KeyboardVoiceTarget?
  private var lastInput: ObjectIdentifier?
  private var visible = false
  private var active = false
  private var writing = false
  private var lastDocumentWrite = -TimeInterval.infinity
  private var session: KeyboardVoiceSession?
  private var legacy: UUID?
  private var task: Task<Void, Never>?
  private var notifications = Set<AnyCancellable>()
  private var panel: KeyboardVoicePanel?
  private var draft = KeyboardVoiceDraft()
  private var probeAt: TimeInterval?
  private var ackDeadline: TimeInterval = 0
  private var heartbeatAt: TimeInterval = 0
  private var launchFailure: VoiceSessionStore.Failure?
  private var lastDraftText: String?
  private var meter: Double = 0
  /// The recognized text while AI cleans it up. It is already visible as a draft.
  private var refining: (text: String, send: Bool)?
  private var refinement: Task<Void, Never>?

  // Replaced in tests.
  var launchInBackground = VoiceBackgroundLaunch.request
  var canRefine: @MainActor () -> Bool = { VoiceRefinement.isAvailable }
  var refineText: @MainActor (String) async -> String? = { await VoiceRefinement.refine($0) }

  var isHostActive: Bool { active }
  var isPresenting: Bool { panel != nil }
  private var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }

  init(keyboard: KeyboardInputViewController, direct: VoiceSessionStore = VoiceSessionStore()) {
    self.keyboard = keyboard
    self.direct = direct
  }

  func appear() {
    visible = true
    active = true
    notifications.removeAll()
    guard keyboard?.hasFullAccess == true else { return }
    if let update = DarwinNotification.observe(VoiceSessionStore.updateNotification, handler: { [weak self] in
      self?.receiveDirect()
    }) { notifications.insert(update) }
    if let result = DarwinNotification.observe(VoiceTransferStore.resultNotification, handler: { [weak self] in
      self?.receiveLegacy()
    }) { notifications.insert(result) }
    receiveLegacy()
  }

  func disappear() {
    insertUnrefined(send: false)
    cancelDirect(clearMark: true)
    visible = false
    notifications.removeAll()
    lastInput = nil
  }

  func hostActive(_ active: Bool) {
    if !active {
      insertUnrefined(send: false)
      cancelDirect(clearMark: true)
      lastInput = nil
    }
    self.active = active
    if active { receiveLegacy() }
  }

  func inputChanged(_ input: UITextInput?, didChange: Bool = false) {
    guard !writing else { return }
    if let input { lastInput = ObjectIdentifier(input as AnyObject) }
    guard session != nil, let target, let proxy = keyboard?.textDocumentProxy else { return }
    // A caret move or host edit commits the visible draft. Continuing would
    // insert the whole transcript a second time.
    let draftDisturbed = didChange && draft.hasMark && uptime - lastDocumentWrite > 0.5
    if !accepts(proxy, target) || draftDisturbed {
      cancelDirect(clearMark: false)
      keyboard?.showVoiceMessage("输入位置已变化，语音已停止。")
    }
  }

  func startHeld() -> UUID? {
    guard session == nil else { return nil }
    start()
    return session?.id
  }

  func endHold(_ id: UUID, cancelled: Bool) {
    guard let session, session.id == id else { return }
    if cancelled {
      cancelDirect(clearMark: true)
    } else if session.acknowledged, refining == nil {
      finish(send: false)
    }
    // Early release leaves the session recording once the app acknowledges it.
  }

  func start() {
    guard let keyboard, visible, active, session == nil else { return }
    guard keyboard.textDocumentProxy.isSecureTextEntry != true else {
      keyboard.showVoiceMessage("密码框不能使用语音输入。")
      return
    }
    dismissPanel()
    let started = KeyboardVoiceTransfer.begin(
      hasFullAccess: keyboard.hasFullAccess,
      beforeRequest: {
        cancelLegacy()
        if keyboard.prepareVoiceDocument() { lastDocumentWrite = uptime }
      },
      request: {
        let proxy = keyboard.textDocumentProxy
        target = KeyboardVoiceTarget(document: proxy.currentDocument, input: lastInput,
                                     proxy: ObjectIdentifier(proxy as AnyObject))
        // The voice page already found that standby is off or unavailable.
        if Self.preferred == .standby, (try? direct.diagnostics())?.level == .foreground {
          openLegacy()
        } else {
          startDirect(Self.preferred)
        }
      }
    )
    if !started {
      keyboard.showVoiceMessage("请在系统设置的键盘页面开启“允许完全访问”，再使用语音输入。")
    }
  }

  private func startDirect(_ attempt: KeyboardVoiceSession.Attempt) {
    guard let keyboard, let level = attempt.directLevel else { return }
    do {
      let id = try direct.begin(level)
      session = KeyboardVoiceSession(attempt: attempt, id: id)
      launchFailure = nil
      let now = uptime
      ackDeadline = now + VoiceSessionStore.acknowledgementTimeout(for: level)
      heartbeatAt = now + 1
      dismissPanel()
      let panel = KeyboardVoicePanel(style: keyboard.keyboardSurfaceStyle)
      self.panel = panel
      panel.sendsTextToAI = canRefine()
      panel.cancel = { [weak self] in self?.cancelDirect(clearMark: true) }
      panel.finish = { [weak self] send in self?.finish(send: send) }
      panel.backspace = { [weak self] in self?.backspace() }
      panel.retry = { [weak self] in self?.start() }
      // Keep the original touch view in the hierarchy until the held space key releases.
      keyboard.view.addSubview(panel)
      NSLayoutConstraint.activate([
        panel.leadingAnchor.constraint(equalTo: keyboard.view.leadingAnchor),
        panel.trailingAnchor.constraint(equalTo: keyboard.view.trailingAnchor),
        panel.topAnchor.constraint(equalTo: keyboard.view.topAnchor),
        panel.bottomAnchor.constraint(equalTo: keyboard.view.bottomAnchor),
      ])
      KeyboardSurfaceStyle.reveal(panel)
      task = Task { [weak self] in
        while let self, self.session?.id == id {
          self.poll()
          do { try await Task.sleep(nanoseconds: 120_000_000) } catch { return }
        }
      }
      if attempt == .background {
        launchInBackground { [weak self] failure in
          guard let self, self.session?.id == id, self.session?.acknowledged == false else { return }
          self.launchFailure = failure
          // A running app may still answer the notification, but not a cold one.
          self.ackDeadline = min(self.ackDeadline, now + VoiceSessionStore.acknowledgementTimeout(for: .standby))
        }
      }
    } catch {
      target = nil
      keyboard.showVoiceMessage("暂时无法打开语音输入，可能已有语音会话正在进行。")
    }
  }

  private func poll() {
    guard let keyboard, keyboard.viewIfLoaded?.window != nil, keyboard.hasFullAccess else {
      cancelDirect(clearMark: false)
      return
    }
    receiveDirect()
    guard let session else { return }
    let now = uptime
    if now >= (probeAt ?? .infinity) {
      let proxy = keyboard.textDocumentProxy
      draft.verify(context(proxy))
      probeAt = nil
      // An update may have arrived while the host was still applying the mark.
      lastDraftText = nil
      displayDraft(session.transcript)
      if refining != nil {
        panel?.showRefining(session.transcript, showsDraft: draft.showsMarkedText)
      } else {
        panel?.render(session.finishing ? "正在完成识别…" : "正在听", text: session.transcript,
                      level: session.finishing ? 0 : meter, canFinish: !session.finishing,
                      showsDraft: draft.showsMarkedText)
      }
    }
    // The app has already ended its side of the session.
    guard refining == nil else { return }
    if !session.acknowledged && now >= ackDeadline {
      let reason = launchFailure ?? .init(session.attempt == .background ? "background.ack" : "standby.ack",
                                        1, "主 App 未确认录音已开始。")
      try? direct.record(failure: reason)
      if let event = self.session?.timeout() { handle(event) }
      return
    }
    if now >= heartbeatAt, probeAt == nil {
      heartbeatAt = now + 1
      if (try? direct.command(for: session.id)) != true {
        receiveDirect()
        if self.session != nil { handle(.failed("语音连接已断开，请重试。")) }
      }
    }
  }

  private func receiveDirect() {
    guard visible, active, let session, let current = try? direct.current(), current.id == session.id else { return }
    let update: VoiceSessionStore.Update
    if current.update.status == .finished || current.update.status == .failed {
      // Give the host a turn to apply the first marked-text call before deciding
      // whether the final text needs a plain insert.
      if let probeAt, uptime < probeAt { return }
      guard let terminal = try? direct.takeTerminal(for: current.id) else { return }
      update = terminal
      if terminal.status == .failed { launchFailure = terminal.failure }
    } else {
      update = current.update
    }
    if let event = self.session?.receive(update, id: current.id, acknowledged: current.acknowledged) { handle(event) }
  }

  private func handle(_ event: KeyboardVoiceSession.Event) {
    switch event {
    case .ignored:
      return
    case let .listening(text, level):
      guard let session else { return }
      Self.preferred = session.attempt
      meter = level
      displayDraft(text)
      panel?.render(session.finishing ? "正在完成识别…" : "正在听", text: text, level: level,
                    canFinish: !session.finishing, showsDraft: draft.showsMarkedText)
    case .fallback:
      // These say nothing about whether a background start works.
      let temporary = ["audio.permission", "audio.busy"].contains(launchFailure?.step ?? "")
      if !temporary { Self.preferred = .standby }
      cancelDirect(clearMark: true)
      openLegacy()
    case let .completed(text, send):
      if !text.isEmpty, currentProxy() != nil, canRefine() {
        refine(text, send: send)
      } else {
        complete(text, send: send)
      }
    case let .failed(message):
      showFailure(message, clearMark: true)
    }
  }

  private func complete(_ text: String, send: Bool) {
    guard let keyboard, let proxy = currentProxy() else {
      cancelDirect(clearMark: false)
      self.keyboard?.showVoiceMessage("无法确认原输入框，语音结果已丢弃。")
      return
    }
    apply(draft.finish(text, send: send, context: context(proxy)), to: proxy)
    if text.isEmpty && !send {
      showFailure("没有识别到文字，请重说。")
    } else {
      cancelDirect(clearMark: false)
    }
  }

  private func refine(_ text: String, send: Bool) {
    guard let id = session?.id else { return }
    refining = (text, send)
    displayDraft(text)
    panel?.showRefining(text, showsDraft: draft.showsMarkedText)
    refinement = Task { [weak self, refineText = self.refineText] in
      let refined = await refineText(text)
      guard let self, self.session?.id == id, self.refining != nil else { return }
      self.refining = nil
      self.complete(refined ?? text, send: send)
      if refined == nil { self.keyboard?.showVoiceMessage("AI 整理未完成，已保留原文。") }
    }
  }

  /// Leaving during the cleanup must not lose what was said.
  private func insertUnrefined(send: Bool) {
    guard let refining else { return }
    self.refining = nil
    refinement?.cancel()
    complete(refining.text, send: send)
  }

  private func finish(send: Bool) {
    if let refining {
      insertUnrefined(send: refining.send)
      return
    }
    guard let session, session.acknowledged, !session.finishing else { return }
    self.session?.finish(send: send)
    panel?.render("正在完成识别…", text: session.transcript, level: 0, canFinish: false,
                  showsDraft: draft.showsMarkedText)
    if (try? direct.command(.finish, for: session.id)) != true {
      receiveDirect()
      if self.session != nil { handle(.failed("语音连接已断开，请重试。")) }
    }
  }

  private func backspace() {
    session?.backspace()
    guard let session else { return }
    displayDraft(session.transcript)
    panel?.render("正在听", text: session.transcript, level: meter, canFinish: !session.finishing, showsDraft: draft.showsMarkedText)
  }

  private func displayDraft(_ text: String) {
    guard text != lastDraftText, !draft.awaitingMark, let proxy = currentProxy() else { return }
    lastDraftText = text
    let actions = draft.show(text, context: context(proxy))
    if draft.awaitingMark { probeAt = uptime + 0.15 }
    apply(actions, to: proxy)
  }

  /// The page enters standby, or records at once when standby is unavailable.
  private func openLegacy() {
    guard let keyboard else { return }
    target = nil
    do {
      legacy = try transfer.begin()
      keyboard.openUrl(URL(string: VoiceSessionStore.standbyRoute))
    } catch {
      keyboard.showVoiceMessage("暂时无法打开语音输入，请重试。")
    }
  }

  /// iOS may recreate the keyboard while the main app is in front, so the
  /// controller that returns takes the result, not only the one that asked.
  private func receiveLegacy() {
    guard visible, active, session == nil, let keyboard, keyboard.viewIfLoaded?.window != nil,
          let text = try? KeyboardVoiceTransfer.take(
            hasFullAccess: keyboard.hasFullAccess, isSecure: keyboard.textDocumentProxy.isSecureTextEntry == true,
            isHostActive: active, result: { try transfer.takeResult() }
          ) else { return }
    legacy = nil
    _ = keyboard.prepareVoiceDocument()
    apply([.insert(text)], to: keyboard.textDocumentProxy)
  }

  private func cancelLegacy() {
    guard let legacy else { return }
    try? transfer.cancel(legacy)
    self.legacy = nil
  }

  private func showFailure(_ message: String, clearMark: Bool = false) {
    cancelDirect(clearMark: clearMark, keepPanel: true)
    panel?.showFailure(message)
  }

  private func dismissPanel() {
    panel?.removeFromSuperview()
    panel = nil
  }

  private func cancelDirect(clearMark: Bool, keepPanel: Bool = false) {
    guard let session else {
      if !keepPanel { dismissPanel() }
      return
    }
    self.session = nil
    task?.cancel()
    task = nil
    refining = nil
    refinement?.cancel()
    refinement = nil
    try? direct.cancel(session.id)
    if clearMark, let proxy = currentProxy() {
      apply(draft.cancel(), to: proxy)
    }
    draft = KeyboardVoiceDraft()
    probeAt = nil
    lastDraftText = nil
    if !keepPanel { dismissPanel() }
    target = nil
  }

  private func currentProxy() -> UITextDocumentProxy? {
    guard visible, active, let target, let keyboard, keyboard.hasFullAccess,
          keyboard.viewIfLoaded?.window != nil else { return nil }
    let proxy = keyboard.textDocumentProxy
    return accepts(proxy, target) ? proxy : nil
  }

  private func accepts(_ proxy: UITextDocumentProxy, _ target: KeyboardVoiceTarget) -> Bool {
    target.accepts(document: proxy.currentDocument, input: lastInput, proxy: ObjectIdentifier(proxy as AnyObject),
                   secure: proxy.isSecureTextEntry == true)
  }

  private func context(_ proxy: UITextDocumentProxy) -> KeyboardVoiceDraft.Context {
    .init(before: proxy.documentContextBeforeInput, selected: proxy.selectedText,
          after: proxy.documentContextAfterInput, hasText: proxy.hasText)
  }

  private func apply(_ actions: [KeyboardVoiceDraft.Action], to proxy: UITextDocumentProxy) {
    guard !actions.isEmpty else { return }
    lastDocumentWrite = uptime
    writing = true
    defer { writing = false }
    for action in actions {
      switch action {
      case let .mark(text):
        proxy.setMarkedText(text, selectedRange: NSRange(location: (text as NSString).length, length: 0))
      case .clearMark:
        proxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
        proxy.unmarkText()
      case .unmark:
        proxy.unmarkText()
      case let .insert(text):
        proxy.insertText(text)
      case .newline:
        proxy.insertText(.newline)
      }
    }
  }
}
