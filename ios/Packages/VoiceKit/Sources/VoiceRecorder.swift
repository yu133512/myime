import AVFoundation

@MainActor
public final class VoiceRecorder {
  private let recognizer = StreamingRecognizer()
  private let relay = CaptureRelay()
  private var engine: AVAudioEngine?
  private var capture: Capture?
  private var generation = UUID()
  private var sessionActive = false
  private var eviction: Task<Void, Never>?

  public init() {}

  public static var hasPermission: Bool {
    if #available(iOS 17.0, *) {
      return AVAudioApplication.shared.recordPermission == .granted
    }
    return AVAudioSession.sharedInstance().recordPermission == .granted
  }

  public static func requestPermission() async -> Bool {
    await withCheckedContinuation { continuation in
      let reply: @Sendable (Bool) -> Void = { continuation.resume(returning: $0) }
      if #available(iOS 17.0, *) {
        AVAudioApplication.requestRecordPermission(completionHandler: reply)
      } else {
        AVAudioSession.sharedInstance().requestRecordPermission(reply)
      }
    }
  }

  /// A running input tap keeps the audio session eligible for background execution.
  /// Without a capture, it drops buffers without reading or retaining their contents.
  public func prepareAudio() throws {
    if let engine {
      if engine.isRunning { return }
      // The system stops the engine when the hardware configuration changes.
      stopAudio()
    }
    defer { if engine == nil { stopAudio() } }
    let session = AVAudioSession.sharedInstance()
    try session.setCategory(.record, mode: .measurement)
    try session.setActive(true)
    sessionActive = true
    let engine = AVAudioEngine()
    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else { throw VoiceError.audioUnavailable }
    input.installTap(onBus: 0, bufferSize: 1_024, format: nil) { [relay = self.relay] buffer, _ in
      relay.accept(buffer)
    }
    engine.prepare()
    do {
      try engine.start()
      self.engine = engine
    } catch {
      input.removeTap(onBus: 0)
      engine.stop()
      throw error
    }
  }

  public func start(
    keepAudio: Bool = false,
    onStarted: @MainActor () -> Void = {},
    onLevel: @escaping @MainActor @Sendable (Double) -> Void = { _ in },
    onPartial: @escaping @MainActor @Sendable (String) -> Void,
    onError: @escaping @MainActor @Sendable () -> Void
  ) async throws {
    cancel(keepAudio: keepAudio)
    eviction?.cancel()
    eviction = nil
    let run = generation
    do {
      try prepareAudio()
      guard let engine else { throw VoiceError.audioUnavailable }
      let capture = try Capture(
        format: engine.inputNode.outputFormat(forBus: 0), recognizer: recognizer,
        onPartial: { [weak self] text in
          DispatchQueue.main.async { [weak self] in
            guard self?.generation == run else { return }
            onPartial(text)
          }
        }, onLevel: { [weak self] level in
          DispatchQueue.main.async { [weak self] in
            guard self?.generation == run else { return }
            onLevel(level)
          }
        }, onError: { [weak self] in
          DispatchQueue.main.async { [weak self] in
            guard self?.generation == run else { return }
            onError()
          }
        })
      self.capture = capture
      // Model creation is queued ahead of the first sample. ACK follows the tap
      // opening, so a cold model load does not consume the launch timeout.
      try await recognizer.start {
        relay.set(capture)
        onStarted()
      }
      guard generation == run, !Task.isCancelled else { throw CancellationError() }
    } catch {
      if generation == run { cancel(keepAudio: keepAudio) }
      throw error
    }
  }

  public func finish(keepAudio: Bool = false) async throws -> String {
    relay.set(nil)
    let drained = capture?.close(drain: true) ?? false
    capture = nil
    if !keepAudio { stopAudio() }
    guard drained else {
      cancel(keepAudio: keepAudio)
      throw VoiceError.audioUnavailable
    }
    let run = generation
    let text = await recognizer.finish()
    if generation == run { scheduleEviction() }
    return text
  }

  public func cancel(keepAudio: Bool = false) {
    generation = UUID()
    relay.set(nil)
    _ = capture?.close(drain: false)
    capture = nil
    if !keepAudio { stopAudio() }
    recognizer.cancel()
    // An existing idle deadline also applies while the app is on standby.
    if eviction == nil { scheduleEviction() }
  }

  private func scheduleEviction() {
    eviction?.cancel()
    eviction = Task { [weak self] in
      do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { return }
      self?.recognizer.unload()
      self?.eviction = nil
    }
  }

  private func stopAudio() {
    if let engine {
      engine.inputNode.removeTap(onBus: 0)
      engine.stop()
      self.engine = nil
    }
    if sessionActive {
      sessionActive = false
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
  }
}

private final class CaptureRelay: @unchecked Sendable {
  private let lock = NSLock()
  private var capture: Capture?

  func set(_ capture: Capture?) {
    lock.lock()
    self.capture = capture
    lock.unlock()
  }

  func accept(_ buffer: AVAudioPCMBuffer) {
    lock.lock()
    let capture = self.capture
    lock.unlock()
    capture?.accept(buffer)
  }
}

/// The tap's buffers are consumed synchronously and only sample arrays leave the tap.
private final class Capture: @unchecked Sendable {
  private let lock = NSLock()
  private let resampler: VoiceResampler
  private let recognizer: StreamingRecognizer
  private let onPartial: @Sendable (String) -> Void
  private let onLevel: @Sendable (Double) -> Void
  private let onError: @Sendable () -> Void
  private var lastMeter = Date.distantPast
  private var openedAt: TimeInterval?
  private var closed = false

  init(format: AVAudioFormat, recognizer: StreamingRecognizer,
       onPartial: @escaping @Sendable (String) -> Void,
       onLevel: @escaping @Sendable (Double) -> Void,
       onError: @escaping @Sendable () -> Void) throws {
    resampler = try VoiceResampler(input: format)
    self.recognizer = recognizer
    self.onPartial = onPartial
    self.onLevel = onLevel
    self.onError = onError
  }

  func accept(_ buffer: AVAudioPCMBuffer) {
    lock.lock()
    defer { lock.unlock() }
    guard !closed, buffer.frameLength > 0 else { return }
    let now = ProcessInfo.processInfo.systemUptime
    let began = openedAt ?? now
    openedAt = began
    guard now - began < 60 else { return }
    do {
      let samples = try resampler.convert(buffer)
      recognizer.append(samples, onPartial: onPartial)
      let now = Date()
      if !samples.isEmpty, now.timeIntervalSince(lastMeter) >= 0.12 {
        lastMeter = now
        let power = samples.reduce(0.0) { $0 + Double($1) * Double($1) }
        onLevel(min(1, sqrt(power / Double(samples.count)) * 6))
      }
    } catch {
      closed = true
      onError()
    }
  }

  func close(drain: Bool) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    guard !closed else { return false }
    closed = true
    if drain {
      do {
        recognizer.append(try resampler.convert(nil))
      } catch {
        return false
      }
    }
    return true
  }
}
