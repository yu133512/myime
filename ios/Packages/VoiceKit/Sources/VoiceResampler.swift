import AVFoundation

final class VoiceResampler {
  private let inputFormat: AVAudioFormat
  private let converter: AVAudioConverter?
  private let output: AVAudioFormat

  init(input: AVAudioFormat) throws {
    guard input.sampleRate > 0, input.channelCount > 0,
          let output = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000,
                                     channels: 1, interleaved: false) else {
      throw VoiceError.audioUnavailable
    }
    inputFormat = input
    self.output = output
    if input == output {
      converter = nil
    } else {
      guard let converter = AVAudioConverter(from: input, to: output) else {
        throw VoiceError.audioUnavailable
      }
      converter.primeMethod = .none
      converter.downmix = input.channelCount > 1
      self.converter = converter
    }
  }

  // Pass nil at end of input to drain the converter.
  func convert(_ input: AVAudioPCMBuffer?) throws -> [Float] {
    if let input, input.format != inputFormat { throw VoiceError.audioUnavailable }
    guard let converter else {
      guard let input, let samples = input.floatChannelData?[0] else { return [] }
      return Array(UnsafeBufferPointer(start: samples, count: Int(input.frameLength)))
    }
    let inputFrames = Double(input?.frameLength ?? 0)
    let scaled = ceil(inputFrames * output.sampleRate / converter.inputFormat.sampleRate)
    let capacity = AVAudioFrameCount(scaled + 512)
    guard let buffer = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else {
      throw VoiceError.audioUnavailable
    }
    var remaining = input
    var error: NSError?
    var result: [Float] = []
    while true {
      let status = converter.convert(to: buffer, error: &error) { _, inputStatus in
        if let data = remaining {
          remaining = nil
          inputStatus.pointee = .haveData
          return data
        }
        inputStatus.pointee = input == nil ? .endOfStream : .noDataNow
        return nil
      }
      if let error { throw error }
      guard status != .error, let samples = buffer.floatChannelData?[0] else {
        throw VoiceError.audioUnavailable
      }
      result.append(contentsOf: UnsafeBufferPointer(start: samples, count: Int(buffer.frameLength)))
      // A full buffer can leave converted audio behind.
      guard status == .haveData, buffer.frameLength > 0 else { return result }
    }
  }
}
