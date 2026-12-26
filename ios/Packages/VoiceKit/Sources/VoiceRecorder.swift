import AVFoundation

@MainActor
public final class VoiceRecorder {
  private let recognizer = StreamingRecognizer()
  private var engine: AVAudioEngine?
  private var capture: Capture?
  private var generation = UUID()
  private var sessionActive = false

  public init() {}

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

  public func start(
    onPartial: @escaping @MainActor @Sendable (String) -> Void,
    onError: @escaping @MainActor @Sendable () -> Void
  ) async throws {
    cancel()
    let run = generation
    do {
      try await recognizer.start()
      guard generation == run, !Task.isCancelled else { throw CancellationError() }
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.record, mode: .measurement)
      try session.setActive(true)
      sessionActive = true

      let engine = AVAudioEngine()
      let input = engine.inputNode
      let format = input.outputFormat(forBus: 0)
      let capture = try Capture(format: format, recognizer: recognizer, onPartial: { [weak self] text in
        DispatchQueue.main.async { [weak self] in
          guard self?.generation == run else { return }
          onPartial(text)
        }
      }, onError: { [weak self] in
        DispatchQueue.main.async { [weak self] in
          guard let self, self.generation == run else { return }
          self.cancel()
          onError()
        }
      })
      self.capture = capture
      self.engine = engine
      capture.install(on: input)
      engine.prepare()
      try engine.start()
    } catch {
      if generation == run { cancel() }
      throw error
    }
  }

  public func finish() async throws -> String {
    guard stopAudio(drain: true) else {
      cancel()
      throw VoiceError.audioUnavailable
    }
    return await recognizer.finish()
  }

  public func cancel() {
    generation = UUID()
    _ = stopAudio(drain: false)
    recognizer.cancel()
  }

  private func stopAudio(drain: Bool) -> Bool {
    if let engine {
      engine.inputNode.removeTap(onBus: 0)
      engine.stop()
      self.engine = nil
    }
    let drained = capture?.close(drain: drain) ?? true
    capture = nil
    if sessionActive {
      sessionActive = false
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
    return drained
  }
}

/// The tap's buffers are consumed synchronously and only sample arrays leave the tap.
private final class Capture: @unchecked Sendable {
  private let lock = NSLock()
  private let resampler: VoiceResampler
  private let recognizer: StreamingRecognizer
  private let onPartial: @Sendable (String) -> Void
  private let onError: @Sendable () -> Void
  private var closed = false

  init(format: AVAudioFormat, recognizer: StreamingRecognizer,
       onPartial: @escaping @Sendable (String) -> Void,
       onError: @escaping @Sendable () -> Void) throws {
    resampler = try VoiceResampler(input: format)
    self.recognizer = recognizer
    self.onPartial = onPartial
    self.onError = onError
  }

  func install(on input: AVAudioInputNode) {
    input.installTap(onBus: 0, bufferSize: 1_024, format: nil) { [weak self] buffer, _ in
      self?.accept(buffer)
    }
  }

  private func accept(_ buffer: AVAudioPCMBuffer) {
    lock.lock()
    defer { lock.unlock() }
    guard !closed, buffer.frameLength > 0 else { return }
    do {
      recognizer.append(try resampler.convert(buffer), onPartial: onPartial)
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
