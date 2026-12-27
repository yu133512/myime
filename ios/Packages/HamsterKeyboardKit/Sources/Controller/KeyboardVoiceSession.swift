import Foundation
import HamsterKit

/// The view controller owns the transport and document. This state only accepts
/// updates from its active attempt, in sequence, and makes fallback decisions.
struct KeyboardVoiceSession {
  enum Attempt: Equatable {
    case background, standby, setupStandby

    var directLevel: VoiceSessionStore.Level? {
      switch self {
      case .background: return .background
      case .standby: return .standby
      case .setupStandby: return nil
      }
    }
  }

  enum Event: Equatable {
    case ignored
    case listening(String, Double)
    case fallback
    case completed(String, send: Bool)
    case failed(String)
  }

  let attempt: Attempt
  let id: UUID
  private(set) var acknowledged = false
  private(set) var finishing = false
  private(set) var finished = false
  private var sequence = 0
  private var send = false
  private var raw = ""
  private var removed: Set<Int> = []
  var transcript: String {
    String(raw.enumerated().compactMap { removed.contains($0.offset) ? nil : $0.element })
  }

  init(attempt: Attempt, id: UUID) {
    self.attempt = attempt
    self.id = id
  }

  mutating func finish(send: Bool) {
    guard !finished, !finishing else { return }
    finishing = true
    self.send = send
  }

  mutating func backspace() {
    guard !finishing, let index = raw.enumerated().reversed().first(where: { !removed.contains($0.offset) }) else { return }
    removed.insert(index.offset)
  }

  mutating func receive(_ update: VoiceSessionStore.Update, id: UUID, acknowledged: Bool = false) -> Event {
    guard id == self.id, !finished, update.sequence > sequence else { return .ignored }
    sequence = update.sequence
    self.acknowledged = self.acknowledged || acknowledged
    switch update.status {
    case .waiting:
      return .ignored
    case .recording:
      self.acknowledged = true
      replaceTranscript(update.text)
      return .listening(transcript, update.level)
    case .finished:
      // Darwin notifications may coalesce: a terminal success implies the
      // shared slot already accepted an acknowledgement for this session.
      finished = true
      replaceTranscript(update.text)
      return .completed(transcript, send: send)
    case .failed:
      if !self.acknowledged, let fallback = self.fallback() { return fallback }
      finished = true
      return .failed(update.failure?.message ?? "录音失败，请重试。")
    }
  }

  mutating func timeout() -> Event {
    guard !finished, !acknowledged, let fallback = self.fallback() else { return .ignored }
    return fallback
  }

  private mutating func fallback() -> Event? {
    guard attempt != .setupStandby else { return nil }
    finished = true
    return .fallback
  }

  private mutating func replaceTranscript(_ text: String) {
    let matchingPrefix = zip(raw, text).prefix(while: { $0.0 == $0.1 }).count
    removed = removed.filter { $0 < matchingPrefix }
    raw = text
  }
}

/// UIKit's marking API returns Void. Use the host's text context to recognize
/// accepted marks. Unconfirmed ones stay live, because some hosts hide marked
/// text from context, and are cleared before the single final insert.
struct KeyboardVoiceDraft {
  struct Context: Equatable {
    let before: String?
    let selected: String?
    let after: String?
    let hasText: Bool
  }

  enum Action: Equatable {
    case mark(String)
    case clearMark
    case unmark
    case insert(String)
    case newline
  }

  private enum Mode {
    case unused, probing(Context, String), marked, unverified
  }

  private var mode = Mode.unused
  private var replacedSelection: String?

  var awaitingMark: Bool {
    if case .probing = mode { return true }
    return false
  }

  var showsMarkedText: Bool {
    if case .marked = mode { return true }
    return false
  }

  var hasMark: Bool {
    if case .unused = mode { return false }
    return true
  }

  mutating func show(_ text: String, context: Context) -> [Action] {
    switch mode {
    case .unused:
      guard !text.isEmpty else { return [] }
      replacedSelection = context.selected
      mode = .probing(context, text)
      return [.mark(text)]
    case .marked, .unverified:
      return [.mark(text)]
    case .probing:
      return []
    }
  }

  mutating func verify(_ context: Context) {
    guard case let .probing(baseline, text) = mode else { return }
    let visibleBefore = context.before.map { $0.hasSuffix(text) || (!$0.isEmpty && text.hasSuffix($0)) } ?? false
    let showsDraft = context != baseline && (visibleBefore || context.selected == text)
    mode = showsDraft ? .marked : .unverified
  }

  mutating func finish(_ text: String, send: Bool, context: Context) -> [Action] {
    verify(context)
    var actions: [Action]
    if case .marked = mode {
      actions = text.isEmpty ? clearActions : [.mark(text), .unmark]
    } else {
      if case .unverified = mode {
        actions = text.isEmpty ? clearActions : [.clearMark, .insert(text)]
      } else {
        actions = text.isEmpty ? [] : [.insert(text)]
      }
    }
    mode = .unused
    replacedSelection = nil
    if send { actions.append(.newline) }
    return actions
  }

  mutating func cancel() -> [Action] {
    let actions: [Action]
    switch mode {
    case .marked, .probing, .unverified:
      // Clearing an outstanding probe also handles an asynchronously applied mark.
      actions = clearActions
    case .unused:
      actions = []
    }
    mode = .unused
    replacedSelection = nil
    return actions
  }

  private var clearActions: [Action] {
    if let replacedSelection, !replacedSelection.isEmpty { return [.mark(replacedSelection), .unmark] }
    return [.clearMark]
  }
}

struct KeyboardVoiceTarget {
  let document: UUID?
  let input: ObjectIdentifier?
  let proxy: ObjectIdentifier

  func accepts(document currentDocument: UUID?, input currentInput: ObjectIdentifier?,
               proxy currentProxy: ObjectIdentifier, secure: Bool) -> Bool {
    guard !secure, proxy == currentProxy else { return false }
    // The document identifies the field. Input objects may be recreated per callback.
    if let document, let currentDocument { return document == currentDocument }
    return input == nil || input == currentInput
  }
}
