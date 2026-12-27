import Foundation
import SherpaOnnxC

public enum VoiceError: Error {
  case missingModel
  case recognizerUnavailable
  case audioUnavailable
}

/// All Sherpa handles and inference are confined to the same serial queue.
final class StreamingRecognizer: @unchecked Sendable {
  private let queue = DispatchQueue(label: "app.myime.voice.decode", qos: .userInitiated)
  private var recognizer: OpaquePointer?
  private var stream: OpaquePointer?
  private var receivedSamples = false
  private var partial = ""

  private var idleSince: TimeInterval?

  deinit { releaseHandles() }

  // Start/finish enqueue from the caller's main-actor turn before suspending.
  @MainActor
  func start(onQueued: @MainActor () -> Void = {}) async throws {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      queue.async {
        self.releaseStream()
        if let idleSince = self.idleSince, ProcessInfo.processInfo.systemUptime - idleSince >= 60 {
          self.releaseHandles()
        }
        do {
          try self.load()
          continuation.resume()
        } catch {
          self.releaseHandles()
          continuation.resume(throwing: error)
        }
      }
      onQueued()
    }
  }

  func append(_ samples: [Float], onPartial: (@Sendable (String) -> Void)? = nil) {
    guard !samples.isEmpty else { return }
    queue.async {
      guard let recognizer = self.recognizer, let stream = self.stream else { return }
      self.receivedSamples = true
      self.accept(samples, stream: stream)
      let text = self.decode(recognizer, stream: stream)
      if text != self.partial {
        self.partial = text
        onPartial?(text)
      }
    }
  }

  @MainActor
  func finish() async -> String {
    await withCheckedContinuation { continuation in
      queue.async {
        defer { self.releaseStream() }
        guard self.receivedSamples, let recognizer = self.recognizer, let stream = self.stream else {
          continuation.resume(returning: "")
          return
        }
        // The CTC decoder only decodes complete chunks. Pad the final speech chunk.
        self.accept(Array(repeating: 0, count: 9_600), stream: stream)
        SherpaOnnxOnlineStreamInputFinished(stream)
        continuation.resume(returning: self.decode(recognizer, stream: stream))
      }
    }
  }

  func cancel() {
    queue.async { self.releaseStream() }
  }

  func unload() {
    queue.async { self.releaseHandles() }
  }

  static func modelFile(_ name: String, extension suffix: String) throws -> URL {
    guard let url = Bundle.module.url(forResource: name, withExtension: suffix, subdirectory: "Model"),
          FileManager.default.isReadableFile(atPath: url.path) else { throw VoiceError.missingModel }
    return url
  }

  private func load() throws {
    if recognizer == nil { recognizer = try loadModel() }
    guard let recognizer, let newStream = SherpaOnnxCreateOnlineStream(recognizer) else {
      throw VoiceError.recognizerUnavailable
    }
    stream = newStream
    idleSince = nil
  }

  private func loadModel() throws -> OpaquePointer? {
    let model = try Self.modelFile("model.int8", extension: "onnx")
    let tokens = try Self.modelFile("tokens", extension: "txt")
    return model.path.withCString { modelPath in
      tokens.path.withCString { tokensPath in
        "cpu".withCString { provider in
          "greedy_search".withCString { method in
            var config = SherpaOnnxOnlineRecognizerConfig()
            config.feat_config.sample_rate = 16_000
            config.feat_config.feature_dim = 80
            config.model_config.zipformer2_ctc = SherpaOnnxOnlineZipformer2CtcModelConfig(model: modelPath)
            config.model_config.tokens = tokensPath
            config.model_config.num_threads = 2
            config.model_config.provider = provider
            // CTC ConvertCtc uses SymbolTable.IsByteBpe and DecodeByteBpe on tokens.txt.
            config.decoding_method = method
            config.enable_endpoint = 0
            return SherpaOnnxCreateOnlineRecognizer(&config)
          }
        }
      }
    }
  }

  private func accept(_ samples: [Float], stream: OpaquePointer) {
    samples.withUnsafeBufferPointer { data in
      SherpaOnnxOnlineStreamAcceptWaveform(stream, 16_000, data.baseAddress, Int32(data.count))
    }
  }

  private func decode(_ recognizer: OpaquePointer, stream: OpaquePointer) -> String {
    var decoded = false
    while SherpaOnnxIsOnlineStreamReady(recognizer, stream) != 0 {
      SherpaOnnxDecodeOnlineStream(recognizer, stream)
      decoded = true
    }
    guard decoded, let result = SherpaOnnxGetOnlineStreamResult(recognizer, stream) else { return partial }
    defer { SherpaOnnxDestroyOnlineRecognizerResult(result) }
    guard let text = result.pointee.text else { return "" }
    return String(cString: text).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private func releaseHandles() {
    releaseStream()
    if let recognizer { SherpaOnnxDestroyOnlineRecognizer(recognizer) }
    self.recognizer = nil
    idleSince = nil
  }

  private func releaseStream() {
    if let stream { SherpaOnnxDestroyOnlineStream(stream) }
    self.stream = nil
    if recognizer != nil, idleSince == nil { idleSince = ProcessInfo.processInfo.systemUptime }
    receivedSamples = false
    partial = ""
  }
}
