import Foundation

/// What this person typed after a word, and how often. Not thread-safe.
public final class AssociationHabits {
  public struct Use: Equatable {
    public let next: String
    public fileprivate(set) var count: Int
    fileprivate var last: Int
  }

  public static let limit = 5000
  public static let maximumCount = 30

  private var uses: [String: [Use]] = [:]
  private var clock = 0
  public private(set) var size = 0

  public init() {}

  /// Lines are ordered oldest use first. Damaged lines are skipped.
  public convenience init(text: String) {
    self.init()
    for line in text.split(separator: "\n") {
      let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
      guard fields.count == 3, !fields[0].isEmpty, !fields[1].isEmpty,
            let count = Int(fields[2]), (1 ... Self.maximumCount).contains(count),
            uses[fields[0]]?.contains(where: { $0.next == fields[1] }) != true else { continue }
      clock += 1
      uses[fields[0], default: []].append(Use(next: fields[1], count: count, last: clock))
      size += 1
    }
    if size > Self.limit { trim() }
  }

  public var text: String {
    ordered { $0.last < $1.last }.map { "\($0.context)\t\($0.use.next)\t\($0.use.count)\n" }.joined()
  }

  /// Most used first, then most recent.
  public func next(_ context: String) -> [Use] {
    (uses[context] ?? []).sorted { ($0.count, $0.last) > ($1.count, $1.last) }
  }

  public func record(_ context: String, next: String) {
    clock += 1
    var known = uses[context] ?? []
    if let index = known.firstIndex(where: { $0.next == next }) {
      known[index].count += 1
      known[index].last = clock
      // Halving keeps old favourites from outweighing what is used now.
      if known[index].count > Self.maximumCount {
        for index in known.indices { known[index].count = (known[index].count + 1) / 2 }
      }
      uses[context] = known
      return
    }
    known.append(Use(next: next, count: 1, last: clock))
    uses[context] = known
    size += 1
    if size > Self.limit { trim() }
  }

  private func ordered(by precedes: (Use, Use) -> Bool) -> [(context: String, use: Use)] {
    uses.flatMap { context, known in known.map { (context: context, use: $0) } }
      .sorted { precedes($0.use, $1.use) }
  }

  private func trim() {
    let excess = size - Self.limit + Self.limit / 10
    for (context, use) in ordered(by: { ($0.count, $0.last) < ($1.count, $1.last) }).prefix(excess) {
      uses[context]?.removeAll { $0 == use }
      if uses[context]?.isEmpty == true { uses[context] = nil }
      size -= 1
    }
  }
}
