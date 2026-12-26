import HamsterKit
import UIKit

final class KeyboardClipboardPanel: UIView, UITableViewDataSource, UITableViewDelegate {
  private struct Row {
    let id: UUID
    let preview: String
    let isPinned: Bool
  }

  private let store: ClipboardHistoryStore
  private let hasFullAccess: () -> Bool
  private let onInsert: (String) -> Void
  private var rows: [Row] = []
  private var confirmingClear = false

  private let table = UITableView(frame: .zero, style: .plain)
  private let message = UILabel()
  private let back = UIButton(type: .system)
  private let clear = UIButton(type: .system)
  private let cancel = UIButton(type: .system)

  init(store: ClipboardHistoryStore, hasFullAccess: @escaping () -> Bool,
       onInsert: @escaping (String) -> Void, onReturn: @escaping () -> Void) {
    self.store = store
    self.hasFullAccess = hasFullAccess
    self.onInsert = onInsert
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false

    back.setTitle("返回", for: .normal)
    back.accessibilityLabel = "返回键盘"
    back.addAction(UIAction { _ in onReturn() }, for: .touchUpInside)
    clear.addAction(UIAction { [weak self] _ in self?.clearTapped() }, for: .touchUpInside)
    cancel.setTitle("取消", for: .normal)
    cancel.accessibilityLabel = "取消清空"
    cancel.addAction(UIAction { [weak self] _ in self?.setConfirmation(false) }, for: .touchUpInside)

    let spacer = UIView()
    let header = UIStackView(arrangedSubviews: [back, spacer, cancel, clear])
    header.spacing = 12
    header.translatesAutoresizingMaskIntoConstraints = false
    addSubview(header)

    table.backgroundColor = .clear
    table.dataSource = self
    table.delegate = self
    table.rowHeight = UITableView.automaticDimension
    table.estimatedRowHeight = 48
    table.register(UITableViewCell.self, forCellReuseIdentifier: "entry")
    table.translatesAutoresizingMaskIntoConstraints = false
    addSubview(table)

    message.textAlignment = .center
    message.numberOfLines = 0
    message.translatesAutoresizingMaskIntoConstraints = false
    addSubview(message)

    NSLayoutConstraint.activate([
      header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
      header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
      header.topAnchor.constraint(equalTo: topAnchor),
      header.heightAnchor.constraint(greaterThanOrEqualToConstant: 40),
      table.topAnchor.constraint(equalTo: header.bottomAnchor),
      table.leadingAnchor.constraint(equalTo: leadingAnchor),
      table.trailingAnchor.constraint(equalTo: trailingAnchor),
      table.bottomAnchor.constraint(equalTo: bottomAnchor),
      message.centerYAnchor.constraint(equalTo: table.centerYAnchor),
      message.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
      message.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
    ])
    reloadHistory()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func setStyle(_ style: CandidateBarStyle) {
    backgroundColor = style.toolbarButtonBackgroundColor
    tintColor = style.toolbarButtonFrontColor
    message.textColor = tintColor
    table.separatorColor = tintColor.withAlphaComponent(0.25)
    table.reloadData()
  }

  func reloadHistory() {
    guard hasFullAccess() else {
      show([], message: "请开启键盘的完全访问权限")
      return
    }
    do {
      let history = try store.snapshot()
      guard history.settings.isEnabled else {
        show([], message: "剪贴板历史已关闭，请在主 App 设置中开启")
        return
      }
      show(history.entries, message: history.entries.isEmpty ? "暂无剪贴板记录" : nil)
    } catch {
      show([], message: "剪贴板历史不可用")
    }
  }

  private func show(_ entries: [ClipboardHistoryEntry], message: String?) {
    rows = entries.map { Row(id: $0.id, preview: $0.preview, isPinned: $0.isPinned) }
    table.reloadData()
    setConfirmation(confirmingClear && entries.contains { !$0.isPinned })
    self.message.text = confirmingClear ? "清空所有未固定记录？" : message
    self.message.isHidden = self.message.text == nil
    table.isHidden = confirmingClear || entries.isEmpty
  }

  private func setConfirmation(_ isConfirming: Bool) {
    confirmingClear = isConfirming
    cancel.isHidden = !isConfirming
    clear.isHidden = !rows.contains { !$0.isPinned }
    clear.setTitle(isConfirming ? "确认清空" : "清空", for: .normal)
    clear.accessibilityLabel = isConfirming ? "确认清空未固定记录" : "清空未固定记录"
    if !rows.isEmpty {
      message.text = isConfirming ? "清空所有未固定记录？" : nil
      message.isHidden = !isConfirming
      table.isHidden = isConfirming
    }
  }

  private func clearTapped() {
    guard confirmingClear else {
      setConfirmation(true)
      return
    }
    setConfirmation(false)
    mutate { try store.clear(includingPinned: false) }
  }

  private func mutate(_ operation: () throws -> Void) {
    guard hasFullAccess() else {
      reloadHistory()
      return
    }
    do {
      try operation()
      reloadHistory()
    } catch {
      show([], message: "剪贴板历史不可用")
    }
  }

  func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    rows.count
  }

  func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let cell = tableView.dequeueReusableCell(withIdentifier: "entry", for: indexPath)
    let entry = rows[indexPath.row]
    var content = cell.defaultContentConfiguration()
    content.text = entry.preview
    content.textProperties.color = tintColor
    content.textProperties.numberOfLines = 2
    content.image = entry.isPinned ? UIImage(systemName: "pin.fill") : nil
    content.imageProperties.tintColor = tintColor
    cell.contentConfiguration = content
    cell.backgroundColor = .clear
    cell.accessibilityTraits = .button
    cell.accessibilityLabel = entry.isPinned ? "已固定，" + entry.preview : entry.preview
    cell.accessibilityHint = "插入剪贴板文本"
    return cell
  }

  func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    tableView.deselectRow(at: indexPath, animated: false)
    guard hasFullAccess(), let history = try? store.snapshot(), history.settings.isEnabled,
          let entry = history.entries.first(where: { $0.id == rows[indexPath.row].id })
    else {
      reloadHistory()
      return
    }
    onInsert(entry.text)
  }

  func tableView(_ tableView: UITableView,
                 trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
    let entry = rows[indexPath.row]
    let pin = UIContextualAction(style: .normal, title: entry.isPinned ? "取消固定" : "固定") { [weak self] _, _, done in
      guard let self else { done(false); return }
      self.mutate { try self.store.setPinned(!entry.isPinned, id: entry.id) }
      done(true)
    }
    let delete = UIContextualAction(style: .destructive, title: "删除") { [weak self] _, _, done in
      guard let self else { done(false); return }
      self.mutate { try self.store.delete(id: entry.id) }
      done(true)
    }
    let actions = UISwipeActionsConfiguration(actions: [delete, pin])
    actions.performsFirstActionWithFullSwipe = false
    return actions
  }
}
