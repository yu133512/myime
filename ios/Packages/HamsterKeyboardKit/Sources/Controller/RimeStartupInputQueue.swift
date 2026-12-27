struct RimeStartupInputQueue<Input> {
  private let limit: Int
  private var entries: [(input: Input, isCharacter: Bool)] = []

  init(limit: Int = 64) {
    self.limit = limit
  }

  var isEmpty: Bool { entries.isEmpty }

  @discardableResult
  mutating func append(_ input: Input, isCharacter: Bool = false) -> Bool {
    guard entries.count < limit else { return false }
    entries.append((input, isCharacter))
    return true
  }

  mutating func undoLastCharacter() -> Bool {
    guard let index = entries.lastIndex(where: { $0.isCharacter }) else { return false }
    entries.remove(at: index)
    return true
  }

  mutating func replay(engineAvailable: Bool, handle: (Input, Bool) -> Bool) {
    let queued = entries
    removeAll()
    for entry in queued {
      guard handle(entry.input, engineAvailable) else { break }
    }
  }

  mutating func removeAll() {
    entries.removeAll()
  }
}
