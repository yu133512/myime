import Foundation
import HamsterKit
import XCTest

final class WanxiangSnapshotTests: XCTestCase {
  func testValidation() throws {
    let root = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
    let sample = root.appendingPathComponent("shared/dict/sample.userdb.txt")
    let original = try WanxiangSnapshot.read(sample)
    let text = try XCTUnwrap(String(data: original, encoding: .utf8))
    var keys = [String]()
    XCTAssertEqual(try WanxiangSnapshot.validate(original) { key, _ in keys.append(key) }, 3)
    XCTAssertTrue(keys.contains("miāo shū fǎ \t喵输法"))

    let invalid: [(Data, String)] = [
      (Data(text.replacingOccurrences(of: "/db_type\tuserdb", with: "/db_type\ttabledb").utf8),
       "请选择 Rime 用户词典文件"),
      (Data(text.replacingOccurrences(of: "/db_name\twanxiang.userdb", with: "/db_name\tother.userdb").utf8),
       "请选择万象用户词典"),
      (Data(), "词库文件为空"),
      (original + Data([0xc3, 0x28]), "词库文件必须使用 UTF-8 编码"),
      (original + Data("bad row\n".utf8), "词库第 10 行格式错误"),
      (Data(count: WanxiangSnapshot.maxBytes + 1), "词库文件超过 50 MB"),
    ]
    for (data, message) in invalid {
      XCTAssertThrowsError(try WanxiangSnapshot.validate(data)) { error in
        XCTAssertEqual(error.localizedDescription, message)
      }
    }
  }
}
