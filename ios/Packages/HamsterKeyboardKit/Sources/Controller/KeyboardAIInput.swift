import Foundation
import HamsterKit

enum KeyboardAISource: Equatable {
  case selection(String)
  case beforeCursor(String)
  case clipboard(String)

  var text: String {
    switch self {
    case .selection(let text), .beforeCursor(let text), .clipboard(let text): return text
    }
  }

  var caption: String {
    switch self {
    case .selection: return "选中的文字"
    case .beforeCursor: return "只处理光标前能读取到的部分"
    case .clipboard: return "你选择的剪贴板消息"
    }
  }

  static func choose(for action: AIAction, selected: String?, before: @autoclosure () -> String?) -> Self? {
    if let selected, !selected.isEmpty { return .selection(selected) }
    if action != .reply, let before = before(), !before.isEmpty { return .beforeCursor(before) }
    return nil
  }

  static func recentMessages(_ snapshot: ClipboardHistorySnapshot?) -> [ClipboardHistoryEntry] {
    guard let snapshot, snapshot.settings.isEnabled else { return [] }
    return Array(snapshot.entries.sorted { $0.date > $1.date }.prefix(5))
  }

  // Zero means replacing the selection via insertText. A positive count is in grapheme clusters.
  func deletionCount(selected: String?, before: @autoclosure () -> String?) -> Int? {
    switch self {
    case .selection(let original):
      guard let selected, selected.utf8.elementsEqual(original.utf8) else { return nil }
      return 0
    case .beforeCursor(let original):
      guard selected?.isEmpty != false, let before = before(),
            before.suffix(original.count).utf8.elementsEqual(original.utf8)
      else { return nil }
      return original.count
    case .clipboard:
      return nil
    }
  }
}

enum KeyboardAIAccess: Equatable {
  case allowed, secure, noFullAccess, inactive

  init(isSecure: Bool, hasFullAccess: Bool, isActive: Bool) {
    if isSecure { self = .secure }
    else if !hasFullAccess { self = .noFullAccess }
    else if !isActive { self = .inactive }
    else { self = .allowed }
  }

  var message: String? {
    switch self {
    case .allowed: return nil
    case .secure: return "密码框不能使用 AI 助手。"
    case .noFullAccess: return "请在系统设置的键盘页面开启「允许完全访问」，再使用 AI 助手。"
    case .inactive: return "输入框已切换，请重新打开 AI 助手。"
    }
  }
}

enum KeyboardAIEditResult {
  case applied
  case sourceChanged
  case selectionActive
  case unavailable
}
