import HamsterKit
import RimeKit
import UIKit
import UniformTypeIdentifiers

final class DictionarySyncViewController: UITableViewController, UIDocumentPickerDelegate {
  private var busy = false

  init() {
    super.init(style: .insetGrouped)
    title = "词库同步"
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { 2 }

  override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
    "文件是未加密的文本，包含你打字学到的词，只发给自己。"
  }

  override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
    var content = cell.defaultContentConfiguration()
    content.text = indexPath.row == 0 ? "导出词库" : "导入词库"
    content.textProperties.color = busy ? .secondaryLabel : view.tintColor
    cell.contentConfiguration = content
    return cell
  }

  override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    tableView.deselectRow(at: indexPath, animated: true)
    guard !busy else { return }
    if indexPath.row == 0 {
      transfer(input: nil, anchor: tableView.cellForRow(at: indexPath))
    } else {
      let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.plainText], asCopy: false)
      picker.delegate = self
      present(picker, animated: true)
    }
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard !busy, let url = urls.first else { return }
    transfer(input: url, anchor: nil)
  }

  private func transfer(input: URL?, anchor: UIView?) {
    busy = true
    tableView.reloadData()
    navigationItem.rightBarButtonItem = UIBarButtonItem(customView: {
      let indicator = UIActivityIndicatorView(style: .medium)
      indicator.startAnimating()
      return indicator
    }())
    Task {
      defer {
        busy = false
        navigationItem.rightBarButtonItem = nil
        tableView.reloadData()
      }
      do {
        let result = try await Task.detached(priority: .userInitiated) {
          try DictionaryTransfer.run(input: input)
        }.value
        switch result {
        case let .imported(count):
          showMessage("已合并文件中的 \(count) 条词条")
        case let .exported(file):
          guard viewIfLoaded?.window != nil else {
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
            return
          }
          let share = UIActivityViewController(activityItems: [file], applicationActivities: nil)
          let source = anchor?.window == nil ? view : anchor
          share.popoverPresentationController?.sourceView = source
          share.popoverPresentationController?.sourceRect = source?.bounds ?? .zero
          share.completionWithItemsHandler = { _, _, _, _ in
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
          }
          present(share, animated: true)
        }
      } catch let error as WanxiangSnapshot.Problem {
        showMessage(error.localizedDescription)
      } catch let error as RimeDataAccess.Busy {
        showMessage(error.localizedDescription)
      } catch {
        showMessage(input == nil ? "导出失败，请重试。" : "导入失败，无法合并万象词库。")
      }
    }
  }

  private func showMessage(_ message: String) {
    guard viewIfLoaded?.window != nil else { return }
    let alert = UIAlertController(title: "词库同步", message: message, preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: "好", style: .default))
    present(alert, animated: true)
  }
}

private enum DictionaryTransfer {
  enum Result {
    case imported(Int)
    case exported(URL)
  }

  static func run(input: URL?) throws -> Result {
    let files = FileManager.default
    var workspace = files.temporaryDirectory.appendingPathComponent("myime-dict-\(UUID().uuidString)", isDirectory: true)
    try files.createDirectory(at: workspace, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: workspace) }
    var resources = URLResourceValues()
    resources.isExcludedFromBackup = true
    try workspace.setResourceValues(resources)
    let stagedInput = workspace.appendingPathComponent(WanxiangSnapshot.filename)
    var count = 0
    if let input {
      let accessed = input.startAccessingSecurityScopedResource()
      defer { if accessed { input.stopAccessingSecurityScopedResource() } }
      let data = try WanxiangSnapshot.read(input)
      count = try WanxiangSnapshot.validate(data)
      try data.write(to: stagedInput)
    }

    let lease = try RimeDataAccess.acquire()
    return try lease.withLease {
      let active = FileManager.appGroupUserDataDirectoryURL.appendingPathComponent(WanxiangSnapshot.database)
      let local = FileManager.sandboxUserDataDirectory.appendingPathComponent(WanxiangSnapshot.database)
      let staged = workspace.appendingPathComponent(WanxiangSnapshot.database)
      let source = files.fileExists(atPath: active.path) ? active : local
      if files.fileExists(atPath: source.path) { try files.copyItem(at: source, to: staged) }
      let installation = source.deletingLastPathComponent().appendingPathComponent("installation.yaml")
      let snapshot = try WanxiangDictionary.transfer(
        workspace: workspace, shared: FileManager.sandboxSharedSupportDirectory,
        incoming: input == nil ? nil : stagedInput, installationID: installation.rimeInstallationID()
      )
      if input != nil {
        try RimeDataAccess.replaceItem(copying: staged, at: active)
        UserDefaults.hamster.overrideRimeDirectory = true
        return .imported(count)
      }

      let date = DateFormatter()
      date.locale = Locale(identifier: "en_US_POSIX")
      date.dateFormat = "yyyyMMdd"
      var share = files.temporaryDirectory.appendingPathComponent("myime-share-\(UUID().uuidString)", isDirectory: true)
      try files.createDirectory(at: share, withIntermediateDirectories: false)
      do {
        try share.setResourceValues(resources)
        let file = share.appendingPathComponent("MyIME-词库-\(date.string(from: Date())).txt")
        try files.moveItem(at: snapshot, to: file)
        return .exported(file)
      } catch {
        try? files.removeItem(at: share)
        throw error
      }
    }
  }
}
