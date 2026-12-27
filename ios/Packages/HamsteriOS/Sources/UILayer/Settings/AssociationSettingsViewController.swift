import HamsterKit
import SwiftUI
import UIKit

final class AssociationSettingsViewController: UIHostingController<AssociationSettingsPage> {
  init() {
    super.init(rootView: AssociationSettingsPage())
    title = "打字联想"
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }
}

@MainActor
struct AssociationSettingsPage: View {
  @State private var isEnabled = true
  @State private var confirmingClear = false
  @State private var message = ""

  private let store = AssociationStore()

  var body: some View {
    List {
      Section {
        Toggle("打字联想", isOn: Binding(
          get: { isEnabled },
          set: {
            isEnabled = $0
            store.isEnabled = $0
          }
        ))
      } footer: {
        Text("打完字后显示常接的词，你常用的排在最前。习惯只存在本机，不进入备份和词库同步。需要打开“允许完全访问”才能长期记住。")
      }

      Section {
        Button("清空联想习惯", role: .destructive) { confirmingClear = true }
      } footer: {
        Text(message)
      }
    }
    .alert("清空联想习惯？", isPresented: $confirmingClear) {
      Button("取消", role: .cancel) {}
      Button("确认清空", role: .destructive) { clear() }
    } message: {
      Text("忘掉你常接的词，不影响已学到的词库。")
    }
    .onAppear { isEnabled = store.isEnabled }
  }

  private func clear() {
    do {
      try store.clear()
      message = "已清空联想习惯。"
    } catch {
      message = "清空失败，请重试。"
    }
  }
}
