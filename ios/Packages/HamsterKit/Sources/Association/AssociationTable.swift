import Foundation

/// Read-only view of `association.txt`: lines of `context<TAB>next next` sorted by UTF-8 bytes.
/// The file is memory-mapped, so it hardly counts towards the keyboard's memory limit.
public struct AssociationTable {
  private static let newline = UInt8(ascii: "\n")
  private static let tab = UInt8(ascii: "\t")
  private let data: Data

  public init(data: Data) {
    self.data = data
  }

  static var bundledURL: URL? { Bundle.module.url(forResource: "association", withExtension: "txt") }

  public static func bundled() -> AssociationTable? {
    guard let url = bundledURL,
          let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return nil }
    return AssociationTable(data: data)
  }

  public func contains(_ context: String) -> Bool {
    data.withUnsafeBytes { Self.find(context, in: $0) != nil }
  }

  public func next(_ context: String) -> [String] {
    data.withUnsafeBytes { bytes in
      guard let start = Self.find(context, in: bytes) else { return [] }
      var end = start
      while end < bytes.count, bytes[end] != Self.newline { end += 1 }
      return String(decoding: bytes[start ..< end], as: UTF8.self).split(separator: " ").map(String.init)
    }
  }

  /// Offset just after the tab of the matching line.
  private static func find(_ context: String, in bytes: UnsafeRawBufferPointer) -> Int? {
    let key = Array(context.utf8)
    guard !key.isEmpty else { return nil }
    var low = 0
    var high = bytes.count
    while low < high {
      var start = (low + high) / 2
      while start > low, bytes[start - 1] != newline { start -= 1 }
      var index = 0
      while index < key.count, start + index < bytes.count, bytes[start + index] == key[index] { index += 1 }
      let byte = start + index < bytes.count ? bytes[start + index] : newline
      if index == key.count, byte == tab { return start + index + 1 }
      if index < key.count, byte < key[index] {
        low = start + index
        while low < high, bytes[low] != newline { low += 1 }
        low += 1
      } else {
        high = start
      }
    }
    return nil
  }
}
