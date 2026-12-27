import HamsterKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

final class AISettingsViewController: UIHostingController<AISettingsPage> {
  init() {
    super.init(rootView: AISettingsPage())
    title = "AI 助手"
    rootView.share = { [weak self] in self?.share($0) }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  /// The file can hold the key, so it is deleted as soon as sharing ends.
  private func share(_ file: URL) {
    let remove = { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    guard viewIfLoaded?.window != nil, presentedViewController == nil else {
      _ = remove()
      return
    }
    let share = UIActivityViewController(activityItems: [file], applicationActivities: nil)
    share.popoverPresentationController?.sourceView = view
    share.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 0, height: 0)
    share.popoverPresentationController?.permittedArrowDirections = []
    share.completionWithItemsHandler = { _, _, _, _ in _ = remove() }
    present(share, animated: true)
  }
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

  @State private var choosesKey = false
  @State private var picksFile = false
  @State private var imported: AIConfigFile?

  var share: (URL) -> Void = { _ in }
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

      Section {
        Button("分享配置给别人") { choosesKey = true }
          .disabled(savedSettings == nil || hasUnsavedChanges || test != nil)
          .confirmationDialog("分享 AI 配置", isPresented: $choosesKey, titleVisibility: .visible) {
            if hasKey { Button("包含 Key") { shareConfig(includeKey: true) } }
            Button("不含 Key") { shareConfig(includeKey: false) }
            Button("取消", role: .cancel) {}
          } message: {
            Text(hasKey
              ? "包含 Key：对方导入就能用，费用算在你的账户上。文件没有加密，谁拿到都能用你的 Key。\n不含 Key：对方导入后填写自己的 Key。"
              : "只分享 API 地址和模型名，对方导入后填写自己的 Key。")
          }
        Button("导入别人的配置") { picksFile = true }
          .disabled(test != nil)
          .fileImporter(isPresented: $picksFile, allowedContentTypes: [.json], onCompletion: readConfig)
          .alert("导入这个 AI 配置？", isPresented: confirmsImport, presenting: imported) { file in
            Button("导入") { importConfig(file) }
            Button("取消", role: .cancel) {}
          } message: { file in
            Text(importNote(file))
          }
      } footer: {
        Text("对方也要使用 MyIME，安卓和 iPhone 通用。分享的是已保存的配置，可以选择是否包含 Key。")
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

  private var confirmsImport: Binding<Bool> {
    Binding(get: { imported != nil }, set: { if !$0 { imported = nil } })
  }

  private func shareConfig(includeKey: Bool) {
    do {
      let file = try store.export(includeKey: includeKey).writeForSharing()
      // The dialog has to be gone before the share sheet can be presented.
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { share(file) }
    } catch {
      show(error)
    }
  }

  private func readConfig(_ result: Result<URL, any Error>) {
    guard case let .success(url) = result else { return }
    do {
      let file = try AIConfigFile(contentsOf: url)
      message = nil
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { imported = file }
    } catch {
      show(error)
    }
  }

  private func importNote(_ file: AIConfigFile) -> String {
    """
    接口：\(file.settings.address)
    模型：\(file.settings.model)

    \(file.key == nil ? "文件里没有 Key。更换接口后需要填写你自己的 Key。" : "文件里包含 Key，导入后可以直接使用。")

    会替换现在的 AI 设置。以后使用 AI 和语音整理时，你的文字会发给这个接口，请确认文件来自你信任的人。
    """
  }

  private func importConfig(_ file: AIConfigFile) {
    do {
      let needsKey = try store.importConfig(file)
      key = ""
      message = needsKey ? "已导入，请填写 Key 并保存。" : "已导入"
      refresh(fillFields: true)
    } catch {
      refresh(fillFields: false)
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
