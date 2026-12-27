import Foundation

/// Follows what was just typed and suggests what usually comes next. Rules: shared/association/README.md.
public final class AssociationSession {
  static let wordLimit = 4
  static let contextLimit = 8
  static let suggestionLimit = 15
  static let usual = 2

  private let table: AssociationTable
  public private(set) var habits: AssociationHabits
  public private(set) var hasUnsavedHabits = false
  /// Han characters directly before the cursor that came from this keyboard.
  public private(set) var context = ""
  public private(set) var suggestions: [String] = []
  private var lastText = ""

  public init(table: AssociationTable, habits: AssociationHabits = AssociationHabits()) {
    self.table = table
    self.habits = habits
  }

  public func committed(_ text: String, learn: Bool = true) {
    let characters = Array(text)
    let start = characters.lastIndex { !Self.isHan($0) }.map { $0 + 1 } ?? 0
    let tail = String(characters[start...])
    guard !tail.isEmpty else { return reset() }
    if start > 0 {
      context = ""
      lastText = ""
    }
    if learn { self.learn(tail) }
    context = String((context + tail).suffix(Self.contextLimit))
    lastText = tail
    suggestions = suggest()
  }

  public func reset() {
    context = ""
    lastText = ""
    suggestions = []
  }

  /// Hides the row but keeps the context, so the next word is still learned.
  public func hide() {
    suggestions = []
  }

  public func replaceHabits(_ habits: AssociationHabits) {
    self.habits = habits
    hasUnsavedHabits = false
  }

  public func markSaved() {
    hasUnsavedHabits = false
  }

  private func learn(_ text: String) {
    let words = split(text)
    var pairs: [(from: String, to: String)] = []
    func add(_ from: String, _ to: String) {
      guard from.count <= Self.wordLimit, to.count <= Self.wordLimit,
            !pairs.contains(where: { $0.from == from && $0.to == to }) else { return }
      pairs.append((from, to))
    }
    for (from, to) in zip(words, words.dropFirst()) { add(from, to) }
    if !lastText.isEmpty {
      // A lone character at the edge of a longer text is usually part of a word the list lacks.
      for from in [lastText, split(lastText).last ?? lastText] where from.count > 1 || from == lastText {
        for to in [text, words.first ?? text] where to.count > 1 || to == text { add(from, to) }
      }
    }
    for pair in pairs { habits.record(pair.from, next: pair.to) }
    if !pairs.isEmpty { hasUnsavedHabits = true }
  }

  /// Longest known word first.
  private func split(_ text: String) -> [String] {
    var words: [String] = []
    var rest = Substring(text)
    while !rest.isEmpty {
      let longest = min(Self.wordLimit, rest.count)
      let size = stride(from: longest, to: 1, by: -1).first { table.contains(String(rest.prefix($0))) } ?? 1
      words.append(String(rest.prefix(size)))
      rest = rest.dropFirst(size)
    }
    return words
  }

  private func suggest() -> [String] {
    var usual: [String] = []
    var once: [String] = []
    var common: [String] = []
    for size in stride(from: min(Self.wordLimit, context.count), to: 0, by: -1) {
      if size == 1, !(usual.isEmpty && once.isEmpty && common.isEmpty) { break }
      let word = String(context.suffix(size))
      for use in habits.next(word) {
        if use.count >= Self.usual { usual.append(use.next) } else { once.append(use.next) }
      }
      common += table.next(word)
    }
    var ranked = usual
    ranked += common.prefix(3)
    ranked += once
    ranked += common.dropFirst(3)
    var seen = Set<String>()
    return Array(ranked.filter { seen.insert($0).inserted }.prefix(Self.suggestionLimit))
  }

  private static func isHan(_ character: Character) -> Bool {
    let scalars = character.unicodeScalars
    guard let scalar = scalars.first, scalars.count == 1 else { return false }
    return (0x3400 ... 0x9FFF).contains(scalar.value)
  }
}
