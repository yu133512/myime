import AVFoundation
import Combine
import HamsterKit
import UIKit
import VoiceKit

@MainActor
final class BackgroundVoiceService {
  static let shared = BackgroundVoiceService()

  enum Standby: Int, CaseIterable {
    case off = 0, fiveMinutes = 300, thirtyMinutes = 1800, always = -1

    var title: String {
      switch self {
      case .off: return "关闭"
      case .fiveMinutes: return "5 分钟"
      case .thirtyMinutes: return "30 分钟"
      case .always: return "一直"
      }
    }
  }

  private final class Run {
    let id: UUID
    let level: VoiceSessionStore.Level
    var sequence = 0
    var startedAt: TimeInterval?
    var finishing = false
    var text = ""
    var meter: Double = 0
    var work: Task<Void, Never>?
    var watchdog: Task<Void, Never>?
    var finalizationTask = UIBackgroundTaskIdentifier.invalid

    init(id: UUID, level: VoiceSessionStore.Level) {
      self.id = id
      self.level = level
    }
  }

  let store = VoiceSessionStore()
  private let recorder = VoiceRecorder()
  private var subscriptions = Set<AnyCancellable>()
  private var running: Run?
  private var standbyUntil: TimeInterval?
  private var standbyTimer: Task<Void, Never>?
  private var foreground: UUID?
  private var foregroundError: ((String) -> Void)?
  private var installed = false

  var preference: Standby {
    get {
      let raw = UserDefaults.standard.object(forKey: "voiceStandbySeconds") as? Int
      return raw.flatMap(Standby.init(rawValue:)) ?? .fiveMinutes
    }
    set {
      UserDefaults.standard.set(newValue.rawValue, forKey: "voiceStandbySeconds")
      if newValue == .off { endStandby() }
      else if standbyUntil != nil { scheduleStandby(newValue) }
    }
  }

  private var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }
  var onStandby: Bool { standbyUntil.map { $0 > uptime } ?? false }

  private init() {}

  func install() {
    guard !installed else { return }
    installed = true
    if let observer = DarwinNotification.observe(VoiceSessionStore.commandNotification, handler: { [weak self] in
      self?.reconcile()
    }) {
      subscriptions.insert(observer)
    }
    observe(AVAudioSession.interruptionNotification) { [weak self] notice in
      guard let raw = notice.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
            AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
      self?.audioLost(.init("audio.interruption", Int(raw), "录音被电话或其他音频会话中断。"))
    }
    observe(AVAudioSession.routeChangeNotification) { [weak self] notice in
      guard let raw = notice.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
            let reason = AVAudioSession.RouteChangeReason(rawValue: raw),
            reason != .categoryChange, reason != .unknown else { return }
      let session = AVAudioSession.sharedInstance()
      let previous = notice.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription
      if reason == .noSuitableRouteForCategory ||
          (previous.map { $0.inputs.map(\.uid) != session.currentRoute.inputs.map(\.uid) } ?? false) {
        self?.audioLost(.init("audio.route", Int(raw), "麦克风线路已变化，请重新开始。"))
      }
    }
    observe(AVAudioSession.mediaServicesWereResetNotification) { [weak self] _ in
      self?.audioLost(.init("audio.reset", 1, "系统音频服务已重启，请重新开始。"))
    }
    // Cold background launch has no scene. The request already exists on disk.
    reconcile()
  }

  func enterStandby() -> Bool {
    guard preference != .off, running == nil, foreground == nil, VoiceRecorder.hasPermission else { return false }
    do {
      try recorder.prepareAudio()
      scheduleStandby(preference)
      try? store.record(level: .standby)
      return true
    } catch {
      endStandby()
      try? store.record(failure: audioFailure("standby.audio", error))
      return false
    }
  }

  private func scheduleStandby(_ duration: Standby) {
    standbyTimer?.cancel()
    standbyTimer = nil
    if duration == .always {
      standbyUntil = .infinity
    } else {
      standbyUntil = uptime + Double(duration.rawValue)
      standbyTimer = Task { [weak self] in
        do { try await Task.sleep(nanoseconds: UInt64(duration.rawValue) * 1_000_000_000) } catch { return }
        self?.endStandby()
      }
    }
  }

  private func endStandby() {
    let hadStandby = standbyUntil != nil
    standbyUntil = nil
    standbyTimer?.cancel()
    standbyTimer = nil
    if hadStandby, running == nil, foreground == nil { recorder.cancel() }
  }

  func startForeground(
    _ id: UUID,
    onStarted: @MainActor () -> Void,
    onPartial: @escaping @MainActor @Sendable (String) -> Void,
    onError: @escaping @MainActor @Sendable (String) -> Void
  ) async throws {
    guard running == nil, foreground == nil else { throw VoiceError.audioUnavailable }
    endStandby()
    foreground = id
    foregroundError = onError
    try? store.record(level: .foreground)
    do {
      try await recorder.start(onStarted: onStarted, onPartial: onPartial, onError: { [weak self] in
        guard self?.foreground == id else { return }
        self?.audioLost(.init("foreground.capture", 1, "录音处理失败，请重说。"))
      })
    } catch {
      if foreground == id {
        try? store.record(failure: audioFailure("foreground.start", error))
        cancelForeground(id)
      }
      throw error
    }
  }

  func finishForeground(_ id: UUID) async throws -> String {
    guard foreground == id else { throw CancellationError() }
    defer {
      if foreground == id {
        foreground = nil
        foregroundError = nil
      }
    }
    return try await recorder.finish()
  }

  func cancelForeground(_ id: UUID) {
    guard foreground == id else { return }
    foreground = nil
    foregroundError = nil
    recorder.cancel()
  }

  private func reconcile() {
    let session = try? store.current()
    if let run = running {
      guard let session, session.id == run.id, session.hasLiveKeyboard(at: Date()) else {
        if session?.id == run.id {
          try? store.cancel(run.id)
          try? store.record(failure: .init("keyboard.heartbeat", 5, "键盘已断开，录音已取消。"))
        }
        stop(run)
        return
      }
      guard VoiceRecorder.hasPermission else {
        audioLost(.init("audio.permission", 1, "麦克风权限已关闭，录音已取消。"))
        return
      }
      guard let startedAt = run.startedAt, !run.finishing else { return }
      if session.command == .finish || uptime - startedAt >= 60 { finish(run) }
      return
    }
    guard let session, session.update.status == .waiting,
          Date().timeIntervalSince(session.created) < VoiceSessionStore.acknowledgementTimeout(for: session.level),
          session.hasLiveKeyboard(at: Date()), session.level != .foreground else { return }
    if foreground != nil {
      reject(session, .init("audio.busy", 1, "主 App 正在录音，请先结束录音。"))
    } else if !VoiceRecorder.hasPermission {
      reject(session, .init("audio.permission", 1, "需要在主 App 授权麦克风。"))
    } else if session.level == .standby && !onStandby {
      reject(session, .init("standby.expired", 1, "语音待命已结束。"))
    } else {
      start(session)
    }
  }

  private func start(_ session: VoiceSessionStore.Session) {
    // For a cold suspended launch, activate audio during the launch callback.
    // The tap starts forwarding samples as soon as the model load is queued.
    do {
      try recorder.prepareAudio()
    } catch {
      reject(session, audioFailure("audio.activate", error))
      return
    }
    // A request that arrives during standby must not end it: a new keyboard
    // process always asks for a background start first.
    let run = Run(id: session.id, level: onStandby ? .standby : session.level)
    running = run
    run.watchdog = Task { [weak self, weak run] in
      while let self, let run, self.running === run {
        do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
        self.reconcile()
      }
    }
    run.work = Task { [weak self, weak run] in
      guard let self, let run, self.running === run else { return }
      do {
        try await self.recorder.start(
          keepAudio: true,
          onStarted: {
            run.startedAt = self.uptime
            if self.publish(.recording, for: run) {
              try? self.store.record(level: run.level)
            } else {
              Task { self.stop(run) }
            }
          },
          onLevel: { [weak self, weak run] meter in
            guard let self, let run, self.running === run, !run.finishing else { return }
            run.meter = meter
            _ = self.publish(.recording, for: run)
          },
          onPartial: { [weak self, weak run] text in
            guard let self, let run, self.running === run, !run.finishing else { return }
            run.text = text
            _ = self.publish(.recording, for: run)
          },
          onError: { [weak self, weak run] in
            guard let self, let run else { return }
            self.fail(run, .init("audio.capture", 1, "无法处理麦克风声音，请重试。"))
          })
      } catch {
        guard !Task.isCancelled, !run.finishing else { return }
        self.fail(run, self.audioFailure("audio.start", error))
      }
    }
  }

  private func finish(_ run: Run) {
    run.finishing = true
    run.work = Task { [weak self, weak run] in
      guard let self, let run, self.running === run else { return }
      // Release the microphone immediately, but protect the last offline
      // decode and result publication if iOS suspends the app when audio stops.
      run.finalizationTask = UIApplication.shared.beginBackgroundTask(withName: "FinishVoice") { [weak self, weak run] in
        guard let self, let run else { return }
        self.fail(run, .init("audio.finishTime", 1, "系统结束了后台识别，请重试。"))
      }
      defer { self.endFinalization(run) }
      do {
        let text = try await self.recorder.finish(keepAudio: run.level == .standby && self.onStandby)
        guard self.running === run else { return }
        run.text = text
        _ = self.publish(.finished, for: run)
        run.watchdog?.cancel()
        self.running = nil
        if !self.onStandby { self.recorder.cancel() }
      } catch {
        self.fail(run, self.audioFailure("audio.finish", error))
      }
    }
  }

  @discardableResult
  private func publish(_ status: VoiceSessionStore.Status, for run: Run,
                       failure: VoiceSessionStore.Failure? = nil) -> Bool {
    run.sequence += 1
    return (try? store.publish(.init(run.sequence, status, text: status == .failed ? "" : run.text,
                                     level: run.meter, failure: failure), for: run.id)) == true
  }

  private func reject(_ session: VoiceSessionStore.Session, _ failure: VoiceSessionStore.Failure) {
    try? store.record(failure: failure)
    _ = try? store.publish(.init(1, .failed, failure: failure), for: session.id)
  }

  private func fail(_ run: Run, _ failure: VoiceSessionStore.Failure) {
    guard running === run else { return }
    try? store.record(failure: failure)
    _ = publish(.failed, for: run, failure: failure)
    stop(run)
  }

  private func stop(_ run: Run) {
    guard running === run else { return }
    running = nil
    run.work?.cancel()
    run.watchdog?.cancel()
    endFinalization(run)
    recorder.cancel(keepAudio: run.level == .standby && onStandby)
  }

  private func endFinalization(_ run: Run) {
    guard run.finalizationTask != .invalid else { return }
    let task = run.finalizationTask
    run.finalizationTask = .invalid
    UIApplication.shared.endBackgroundTask(task)
  }

  private func audioLost(_ failure: VoiceSessionStore.Failure) {
    guard running != nil || foreground != nil || onStandby else { return }
    try? store.record(failure: failure)
    endStandby()
    if let running { fail(running, failure) }
    if let foreground {
      let callback = foregroundError
      cancelForeground(foreground)
      callback?(failure.message)
    }
  }

  private func audioFailure(_ step: String, _ error: Error) -> VoiceSessionStore.Failure {
    .init(step, (error as NSError).code, "语音识别或麦克风暂不可用，请重试。")
  }

  private func observe(_ name: Notification.Name, _ handler: @escaping (Notification) -> Void) {
    NotificationCenter.default.publisher(for: name)
      .receive(on: DispatchQueue.main)
      .sink(receiveValue: handler)
      .store(in: &subscriptions)
  }
}
