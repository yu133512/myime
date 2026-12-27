import Foundation

public enum WanxiangSnapshot {
  public static let database = "wanxiang.userdb"
  public static let filename = database + ".txt"
  public static let maxBytes = 50 * 1024 * 1024

  public struct Problem: LocalizedError {
    public let errorDescription: String?

    public init(_ message: String) {
      errorDescription = message
    }
  }

  private static let values = try! NSRegularExpression(
    pattern: #"^c=([+-]?\d+) d=([+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?) t=(\d+)$"#
  )

  public static func read(_ file: URL) throws -> Data {
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }
    var data = Data()
    while let block = try handle.read(upToCount: 32 * 1024), !block.isEmpty {
      guard data.count + block.count <= maxBytes else { throw Problem("词库文件超过 50 MB") }
      data.append(block)
    }
    return data
  }

  @discardableResult
  public static func validate(_ data: Data, bounded: Bool = true, onEntry: (String, Int32) -> Void = { _, _ in }) throws -> Int {
    guard !bounded || data.count <= maxBytes else { throw Problem("词库文件超过 50 MB") }
    guard !data.isEmpty else { throw Problem("词库文件为空") }
    guard let text = String(data: data, encoding: .utf8), !data.starts(with: [0xef, 0xbb, 0xbf]) else {
      throw Problem("词库文件必须使用 UTF-8 编码")
    }
    var metadata: [String: String] = [:]
    var count = 0
    var comments = true
    for (index, bytes) in text.utf8.split(separator: 10, omittingEmptySubsequences: false).enumerated() {
      let line = String(decoding: bytes.last == 13 ? bytes.dropLast() : bytes, as: UTF8.self)
      let badLine = Problem("词库第 \(index + 1) 行格式错误")
      guard !line.utf8.contains(where: { ($0 < 32 && $0 != 9) || $0 == 127 }) else { throw badLine }
      if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
      if comments && line == "# no comment" {
        comments = false
        continue
      }
      if comments && line.hasPrefix("#") {
        if line.hasPrefix("#@") {
          let fields = line.dropFirst(2).split(separator: "\t", omittingEmptySubsequences: false)
          guard count == 0, fields.count == 2, fields[0].hasPrefix("/"),
                !fields[1].trimmingCharacters(in: .whitespaces).isEmpty,
                metadata[String(fields[0])] == nil,
                fields[0] != "/tick" || UInt64(fields[1]) != nil else { throw badLine }
          metadata[String(fields[0])] = String(fields[1])
        }
        continue
      }

      let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
      guard fields.count == 3, !fields[0].trimmingCharacters(in: .whitespaces).isEmpty,
            !fields[1].trimmingCharacters(in: .whitespaces).isEmpty else { throw badLine }
      let value = fields[2].trimmingCharacters(in: .whitespaces)
      guard let match = values.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
            let commits = Range(match.range(at: 1), in: value).flatMap({ Int32(value[$0]) }), commits != Int32.min,
            let decay = Range(match.range(at: 2), in: value).flatMap({ Double(value[$0]) }), decay.isFinite,
            let tickRange = Range(match.range(at: 3), in: value), UInt64(value[tickRange]) != nil else { throw badLine }
      let code = fields[0].hasSuffix(" ") ? String(fields[0]) : String(fields[0]) + " "
      onEntry(code + "\t" + fields[1], commits)
      count += 1
    }
    guard metadata["/db_type"] == "userdb" else { throw Problem("请选择 Rime 用户词典文件") }
    guard metadata["/db_name"] == database || metadata["/db_name"] == "wanxiang" else {
      throw Problem("请选择万象用户词典")
    }
    guard metadata["/user_id"] != nil else { throw Problem("词库缺少用户标识") }
    return count
  }
}
