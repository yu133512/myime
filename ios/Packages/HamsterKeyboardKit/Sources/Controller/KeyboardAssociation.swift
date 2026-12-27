import Combine
import Foundation
import HamsterKit

/// Connects the shared association rules to the text field being edited.
@MainActor
final class KeyboardAssociation {
  /// Shows the given words, or removes the row when empty.
  var show: ([String]) -> Void = { _ in }
  /// Text before the cursor, `nil` when the field does not reveal it.
  var textBefore: () -> String? = { nil }
  var hasText: () -> Bool = { true }
  /// True while pinyin is being composed, when the text before the cursor is not final.
  var isComposing: () -> Bool = { false }

  private let store: AssociationStore
  private let makeTable: () -> AssociationTable?
  private var session: AssociationSession?
  private var changes: AnyCancellable?
  private var saving: Task<Void, Never>?

  init(store: AssociationStore = AssociationStore(),
       makeTable: @escaping () -> AssociationTable? = AssociationTable.bundled) {
    self.store = store
    self.makeTable = makeTable
  }

  func appear() {
    reload()
    changes = DarwinNotification.observe(AssociationStore.didChangeNotification) { [weak self] in self?.reload() }
  }

  func disappear() {
    changes = nil
    saving?.cancel()
    saving = nil
    save()
    reset()
  }

  /// The app may have cleared the habits or changed the setting.
  private func reload() {
    saving?.cancel()
    saving = nil
    reset()
    guard store.isEnabled else {
      session = nil
      return
    }
    if session == nil { session = makeTable().map { AssociationSession(table: $0) } }
    session?.replaceHabits(store.load())
  }

  func committed(_ text: String, isSecure: Bool) {
    guard let session, !isSecure else { return reset() }
    session.committed(text)
    show(session.suggestions)
    if session.hasUnsavedHabits { saveSoon() }
  }

  func offers(_ text: String) -> Bool {
    session?.suggestions.contains(text) == true
  }

  func hide() {
    session?.hide()
    show([])
  }

  func reset() {
    session?.reset()
    show([])
  }

  /// Deleting, sending or moving the cursor leaves other text before it, so the words no longer apply.
  func textChanged() {
    guard isStale else { return }
    // The host reports the text of an insertion slightly after the insertion itself.
    Task { [weak self] in
      try? await Task.sleep(nanoseconds: 150_000_000)
      guard let self, self.isStale else { return }
      self.reset()
    }
  }

  private var isStale: Bool {
    guard let context = session?.context, !context.isEmpty, !isComposing() else { return false }
    guard let before = textBefore() else { return !hasText() }
    return !before.hasSuffix(context)
  }

  private func saveSoon() {
    guard saving == nil else { return }
    saving = Task { [weak self] in
      try? await Task.sleep(nanoseconds: 3_000_000_000)
      guard !Task.isCancelled, let self else { return }
      self.saving = nil
      self.save()
    }
  }

  private func save() {
    guard let session, session.hasUnsavedHabits else { return }
    // Without full access the shared folder is read-only and habits stay in memory.
    if (try? store.save(session.habits)) != nil { session.markSaved() }
  }
}
