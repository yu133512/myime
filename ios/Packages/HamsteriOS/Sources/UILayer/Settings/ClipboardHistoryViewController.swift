import HamsterKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

final class ClipboardHistoryViewController: UIHostingController<ClipboardHistoryPage> {
  init() {
    super.init(rootView: ClipboardHistoryPage())
    title = "剪贴板"
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }
}

@MainActor
struct ClipboardHistoryPage: View {
  @Environment(\.scenePhase) private var scenePhase
  @State private var snapshot: ClipboardHistorySnapshot?
  @State private var query = ""
  @State private var confirmingClear = false
  @State private var clearPinned = false

  private let store = ClipboardHistoryStore()

  var body: some View {
    List {
      Section {
        Toggle("记录剪贴板历史", isOn: Binding(
          get: { snapshot?.settings.isEnabled ?? false },
          set: { enabled in update { try store.updateSettings { $0.isEnabled = enabled } } }
        ))
        Picker("保留时长", selection: Binding(
          get: { snapshot?.settings.retention ?? .thirtyDays },
          set: { retention in update { try store.updateSettings { $0.retention = retention } } }
        )) {
          ForEach(ClipboardRetention.allCases, id: \.self) { retention in
            Text(retentionTitle(retention)).tag(retention)
          }
        }
      } footer: {
        Text("剪贴板历史只存在本机，不进入备份、导出或同步。键盘没显示时复制多条内容，只能记录最后一条。关闭记录后，已有内容保留，仍可在此清空。")
      }
      .disabled(snapshot == nil)

      Section("记录") {
        TextField("搜索剪贴板记录", text: $query)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .accessibilityLabel("搜索剪贴板记录")
        if let snapshot {
          let matches = snapshot.entries.filter { $0.matches(query) }
          if matches.isEmpty {
            Text(query.isEmpty ? "暂无剪贴板记录" : "没有匹配的记录")
              .foregroundStyle(.secondary)
          }
          ForEach(matches) { entry in
            HStack {
              if entry.isPinned {
                Image(systemName: "pin.fill").accessibilityLabel("已固定")
              }
              Text(entry.preview).lineLimit(2)
              Spacer()
              Menu {
                Button("复制") { copy(entry.id) }
                Button(entry.isPinned ? "取消固定" : "固定") {
                  update { try store.setPinned(!entry.isPinned, id: entry.id) }
                }
                Button("删除", role: .destructive) {
                  update { try store.delete(id: entry.id) }
                }
              } label: {
                Image(systemName: "ellipsis.circle").padding(6)
              }
              .accessibilityLabel("记录操作")
            }
            .privacySensitive()
          }
        } else {
          Text("剪贴板历史不可用").foregroundStyle(.secondary)
        }
      }

      Section {
        Button("清空未固定", role: .destructive) { confirmClear(includingPinned: false) }
          .disabled(snapshot?.entries.contains { !$0.isPinned } != true)
        Button("全部清空", role: .destructive) { confirmClear(includingPinned: true) }
          .disabled(snapshot?.entries.isEmpty != false)
      }
    }
    .alert(clearPinned ? "全部清空？" : "清空未固定记录？", isPresented: $confirmingClear) {
      Button("取消", role: .cancel) {}
      Button("确认清空", role: .destructive) {
        update { try store.clear(includingPinned: clearPinned) }
      }
    } message: {
      Text(clearPinned ? "固定记录也会删除。" : "固定记录会保留。")
    }
    .onAppear { reload() }
    .onChange(of: scenePhase) { phase in
      if phase == .active { reload() }
    }
  }

  private func retentionTitle(_ retention: ClipboardRetention) -> String {
    switch retention {
    case .oneDay: return "1 天"
    case .sevenDays: return "7 天"
    case .thirtyDays: return "30 天"
    case .forever: return "永久"
    }
  }

  private func reload() {
    snapshot = try? store.snapshot()
  }

  private func update(_ operation: () throws -> Void) {
    do {
      try operation()
      reload()
    } catch {
      snapshot = nil
    }
  }

  private func confirmClear(includingPinned: Bool) {
    clearPinned = includingPinned
    confirmingClear = true
  }

  private func copy(_ id: UUID) {
    update {
      guard let entry = try store.snapshot().entries.first(where: { $0.id == id }) else { return }
      UIPasteboard.general.setItems([[
        UTType.utf8PlainText.identifier: entry.text,
        ClipboardHistoryStore.transientPasteboardType: Data(),
      ]], options: [.localOnly: true])
    }
  }
}
