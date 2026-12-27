import AVFoundation
import XCTest
@testable import VoiceKit

final class VoiceKitTests: XCTestCase {
  func testPinnedModelRecognizesChineseWavFiles() async throws {
    let recognizer = StreamingRecognizer()
    for sample in ["0", "1"] {
      try await recognizer.start()
      let audio = try samples(named: sample)
      for start in stride(from: 0, to: audio.count, by: 1_600) {
        recognizer.append(Array(audio[start..<min(start + 1_600, audio.count)]))
      }
      let text = await recognizer.finish()
      print("VoiceKit \(sample).wav: \(text)")
      XCTAssertFalse(text.isEmpty)
      let characters = text.unicodeScalars.filter {
        !CharacterSet.whitespacesAndNewlines.contains($0) && !CharacterSet.punctuationCharacters.contains($0)
      }
      let han = characters.filter { (0x4E00...0x9FFF).contains($0.value) }.count
      XCTAssertGreaterThan(han * 2, characters.count)
    }
  }

  func testEmptyAudio() async throws {
    let recognizer = StreamingRecognizer()
    try await recognizer.start()
    let text = await recognizer.finish()
    XCTAssertEqual(text, "")
  }

  func testCancelDiscardsPendingAudio() async throws {
    let recognizer = StreamingRecognizer()
    try await recognizer.start()
    recognizer.append(try samples(named: "0"))
    recognizer.cancel()
    let text = await recognizer.finish()
    XCTAssertEqual(text, "")
  }

  func testRepeatedStartReplacesTheStream() async throws {
    let recognizer = StreamingRecognizer()
    try await recognizer.start()
    recognizer.append(try samples(named: "0"))
    try await recognizer.start()
    let text = await recognizer.finish()
    XCTAssertEqual(text, "")
  }

  func testResamplingLengthAcrossBuffers() throws {
    for rate in [8_000.0, 44_100.0, 48_000.0] {
      let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
      let oneBlock = try resamplingDeficit(format, seconds: 1, blocksPerSecond: 1)
      let tenBlocks = try resamplingDeficit(format, seconds: 1, blocksPerSecond: 10)
      let fiftyBlocks = try resamplingDeficit(format, seconds: 1, blocksPerSecond: 50)
      let fiveHundredBlocks = try resamplingDeficit(format, seconds: 10, blocksPerSecond: 50)
      for deficit in [oneBlock, tenBlocks, fiftyBlocks, fiveHundredBlocks] {
        XCTAssertLessThanOrEqual(abs(deficit), 80, "More than 5 ms at \(rate) Hz: \(deficit) samples")
      }
      // The block size may move the filter's edge by up to 1 ms, once.
      XCTAssertLessThanOrEqual(abs(oneBlock - tenBlocks), 16, "Loss across 10 blocks at \(rate) Hz")
      XCTAssertLessThanOrEqual(abs(tenBlocks - fiftyBlocks), 16, "Loss across 50 blocks at \(rate) Hz")
      // Ten times as many boundaries must not lose more. Allow one sample for rounding.
      XCTAssertLessThanOrEqual(abs(fiftyBlocks - fiveHundredBlocks), 1, "Loss grows from 1 s to 10 s at \(rate) Hz")
    }
  }

  private func resamplingDeficit(_ format: AVAudioFormat, seconds: Int, blocksPerSecond: Int) throws -> Int {
    let frames = AVAudioFrameCount(format.sampleRate / Double(blocksPerSecond))
    let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
    buffer.frameLength = frames
    let channels = try XCTUnwrap(buffer.floatChannelData)
    for channel in 0..<Int(format.channelCount) {
      for frame in 0..<Int(frames) { channels[channel][frame] = 0 }
    }
    let resampler = try VoiceResampler(input: format)
    var total = 0
    for _ in 0..<(seconds * blocksPerSecond) { total += try resampler.convert(buffer).count }
    total += try resampler.convert(nil).count
    return seconds * 16_000 - total
  }

  private func samples(named name: String) throws -> [Float] {
    let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "wav", subdirectory: "test_wavs"))
    let file = try AVAudioFile(forReading: url)
    let format = file.processingFormat
    let resampler = try VoiceResampler(input: format)
    let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1_024))
    var samples: [Float] = []
    while file.framePosition < file.length {
      try file.read(into: buffer)
      guard buffer.frameLength > 0 else { break }
      samples += try resampler.convert(buffer)
    }
    samples += try resampler.convert(nil)
    return samples
  }
}
