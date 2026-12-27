import HamsterKit
import SwiftUI
import UIKit

final class AISettingsViewController: UIHostingController<AISettingsPage> {
  init() {
    super.init(rootView: AISettingsPage())
    title = "AI 助手"
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

@MainActor
struct AISettingsPage: View {
  @Environment(\.scenePhase) private var scenePhase
  @State private var address = ""
  @State private var model = ""
  @State private var key = ""
  @State private var savedSettings: AISettings?
  @State private var hasKey = false
  @State private var message: String?
  @State private var test: Task<Void, Never>?
  @State private var testID: UUID?

  private let store = AISettingsStore()

  var body: some View {
    Form {
      Section {
        TextField("API 地址", text: $address)
          .keyboardType(.URL)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .privacySensitive()
        TextField("模型名", text: $model)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
        SecureField(hasKey ? "填写以更换 Key" : "Key", text: $key)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .privacySensitive()
        if hasKey { Text("Key 已保存").foregroundStyle(.secondary) }
      } footer: {
        Text("公网地址须使用 HTTPS。更换 API 主机并保存后，需要重新填写 Key。")
      }

      Section {
        Button("保存", action: save)
          .disabled(test != nil)
        Button("删除 Key", role: .destructive, action: deleteKey)
          .disabled(test != nil || savedSettings == nil)
      }

      Section {
        if test != nil {
          HStack {
            ProgressView()
            Text("正在测试…")
            Spacer()
            Button("取消", action: cancelTest)
          }
        } else {
          Button("测试连接", action: testConnection)
            .disabled(!hasKey || hasUnsavedChanges)
        }
        if let message { Text(message).foregroundStyle(.secondary) }
      } footer: {
        Text("测试使用已保存的配置，只发送固定短句「\(AIClient.connectionTestText)」。请先保存修改。")
        Text("点击 AI 按钮时，会把所显示的那段文字发给你填写的接口。配置好以后，语音输入说完的文字也会自动发去整理，可在「语音输入」里关闭。费用和数据政策由该服务商决定。")
      }

    }
    .listStyle(.insetGrouped)
    .onAppear { refresh(fillFields: true) }
    .onDisappear {
      cancelTest()
      key = ""
    }
    .onChange(of: scenePhase) { phase in
      if phase == .background {
        cancelTest()
        key = ""
      }
    }
  }

  private var hasUnsavedChanges: Bool {
    address != savedSettings?.address || model != savedSettings?.model || !key.isEmpty
  }

  private func refresh(fillFields: Bool) {
    do {
      let status = try store.status()
      savedSettings = status.settings
      hasKey = status.hasKey
      if fillFields {
        address = status.settings?.address ?? ""
        model = status.settings?.model ?? ""
      }
    } catch {
      hasKey = false
      show(error)
    }
  }

  private func save() {
    do {
      let changedHost = try store.save(AISettings(address: address, model: model), key: key)
      key = ""
      message = changedHost ? "API 主机已更换。请填写新 Key 并再次保存。" : "已保存"
      refresh(fillFields: true)
    } catch {
      refresh(fillFields: false)
      show(error)
    }
  }

  private func deleteKey() {
    do {
      try store.deleteKey()
      key = ""
      message = "Key 已删除"
      refresh(fillFields: false)
    } catch {
      show(error)
    }
  }

  private func testConnection() {
    guard test == nil, hasKey, !hasUnsavedChanges else { return }
    let id = UUID()
    testID = id
    message = nil
    test = Task { @MainActor in
      do {
        _ = try await AIClient.shared.perform(.polish, text: AIClient.connectionTestText)
        guard !Task.isCancelled, testID == id else { return }
        message = "连接成功"
      } catch {
        guard !Task.isCancelled, testID == id else { return }
        show(error)
      }
      testID = nil
      test = nil
    }
  }

  private func cancelTest() {
    if test != nil { message = "已取消测试" }
    testID = nil
    test?.cancel()
    test = nil
  }

  private func show(_ error: any Error) {
    message = (error as? AIError)?.message ?? AIError.settingsUnavailable.message
  }
}
