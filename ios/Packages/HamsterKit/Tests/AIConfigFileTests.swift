@testable import HamsterKit
import XCTest

/// The same files are used by AIConfigFileTest on Android.
final class AIConfigFileTests: XCTestCase {
  private let settings = AISettings(address: "https://api.example.com/v1", model: "model-a")

  private func file(
    format: String = "myime-ai-config", version: Int = 1, address: String = "https://api.example.com/v1",
    model: String = "model-a", rest: String = ""
  ) -> Data {
    Data(#"{"format":"\#(format)","version":\#(version),"address":"\#(address)","model":"\#(model)"\#(rest)}"#.utf8)
  }

  private func assertRejected(_ data: Data, _ error: AIError = .invalidConfig, line: UInt = #line) {
    XCTAssertThrowsError(try AIConfigFile(data: data), line: line) {
      XCTAssertEqual($0 as? AIError, error, line: line)
    }
  }

  func testWritesTheSharedFormat() throws {
    let shared = AIConfigFile(settings: settings, key: "sk-1")
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: shared.encoded()) as? NSDictionary)
    XCTAssertEqual(object, [
      "format": "myime-ai-config", "version": 1, "address": "https://api.example.com/v1",
      "model": "model-a", "key": "sk-1",
    ])
    XCTAssertEqual(try AIConfigFile(data: shared.encoded()), shared)
    let withoutKey = try AIConfigFile(settings: settings, key: nil).encoded()
    XCTAssertFalse(String(decoding: withoutKey, as: UTF8.self).contains("key"))
  }

  func testReadsFilesFromAndroidAndCleansUpTheValues() throws {
    XCTAssertEqual(
      try AIConfigFile(data: file(rest: #","key":"sk-1""#)), AIConfigFile(settings: settings, key: "sk-1"))
    XCTAssertEqual(
      try AIConfigFile(data: Data([0xEF, 0xBB, 0xBF]) + file(
        address: #" https:\/\/api.example.com\/v1\/chat\/completions "#, model: " model-a ",
        rest: #","key":"  ","new":[]"#)),
      AIConfigFile(settings: settings, key: nil))
    XCTAssertEqual(
      try AIConfigFile(data: file(address: "http://192.168.1.2:8080")).settings.address, "http://192.168.1.2:8080")
  }

  func testRejectsOtherFilesAndUnsafeValues() {
    for data in [
      Data(), Data("你好".utf8), Data("[]".utf8), Data("{}".utf8), file(format: "other"), file(version: 2),
      file(model: " "), file(model: #"a\nb"#), file(model: String(repeating: "m", count: 201)),
      file(rest: #","key":1"#), file() + Data(repeating: 0x20, count: AIConfigFile.sizeLimit),
    ] {
      assertRejected(data)
    }
    assertRejected(file(address: "http://example.com"), .invalidAddress)
    assertRejected(file(address: "https://user@example.com"), .invalidAddress)
    assertRejected(file(rest: #","key":"sk 中文""#), .invalidKey)
  }

  func testSharedFileCanBeReadBackAndLargeFilesAreRefused() throws {
    let shared = AIConfigFile(settings: settings, key: nil)
    let url = try shared.writeForSharing()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    XCTAssertEqual(url.lastPathComponent, "MyIME-AI配置.json")
    XCTAssertEqual(try AIConfigFile(contentsOf: url), shared)
    try (file() + Data(repeating: 0x20, count: 1_000_000)).write(to: url)
    XCTAssertThrowsError(try AIConfigFile(contentsOf: url)) { XCTAssertEqual($0 as? AIError, .invalidConfig) }
    XCTAssertThrowsError(try AIConfigFile(contentsOf: url.appendingPathExtension("missing")))
  }
}
