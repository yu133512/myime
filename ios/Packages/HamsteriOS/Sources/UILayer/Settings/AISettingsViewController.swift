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
  @State private var modelsMessage: String?
  @State private var models: ModelList?
  @State private var request: Task<Void, Never>?
  @State private var running: RequestKind?

  @State private var refines = true
  @State private var skipsThinking = true

  @State private var choosesKey = false
  @State private var picksFile = false
  @State private var imported: AIConfigFile?

  private enum RequestKind { case models, test }
  private typealias Finish = @MainActor () -> Void

  private struct ModelList: Identifiable {
    let id = UUID()
    let names: [String]
  }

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
        SecureField(hasKey ? "填写以更换 Key" : "Key", text: $key)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .privacySensitive()
        if hasKey { Text("Key 已保存").foregroundStyle(.secondary) }
        TextField("模型名（可点「获取模型」选择）", text: $model)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
        if running == .models {
          progress("正在获取…")
        } else {
          Button("获取模型", action: fetchModels)
            .disabled(request != nil)
        }
        if let modelsMessage { Text(modelsMessage).foregroundStyle(.secondary) }
      } footer: {
        Text("公网地址须使用 HTTPS。更换 API 主机并保存后，需要重新填写 Key。")
      }

      Section {
        Button("保存", action: save)
          .disabled(request != nil)
        Button("删除 Key", role: .destructive, action: deleteKey)
          .disabled(request != nil || savedSettings == nil)
      }

      Section {
        if running == .test {
          progress("正在测试…")
        } else {
          Button("测试连接", action: testConnection)
            .disabled(request != nil || !hasKey || hasUnsavedChanges)
        }
        if let message { Text(message).foregroundStyle(.secondary) }
      } footer: {
        Text("测试使用已保存的配置，只发送固定短句「\(AIClient.connectionTestText)」。请先保存修改。")
        Text("点击 AI 按钮时，会把所显示的那段文字发给你填写的接口。配置好以后，语音输入说完的文字也会自动发去整理，可在下面关闭。费用和数据政策由该服务商决定。")
      }

      Section {
        Toggle("说完用 AI 整理", isOn: $refines)
          .onChange(of: refines) { VoiceRefinement.isEnabled = $0 }
        Toggle("语音整理关闭深度思考", isOn: $skipsThinking)
          .onChange(of: skipsThinking) { VoiceRefinement.skipsThinking = $0 }
          .disabled(!refines)
      } footer: {
        Text("关闭深度思考后整理更快，适合 DeepSeek 等会先思考再回答的模型。服务不支持时自动按普通方式整理。不影响润色、纠错、翻译和回复。")
      }

      Section {
        Button("分享配置给别人") { choosesKey = true }
          .disabled(savedSettings == nil || hasUnsavedChanges || request != nil)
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
          .disabled(request != nil)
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
    .sheet(item: $models) { list in
      AIModelPicker(names: list.names, current: model) { name in
        model = name
        modelsMessage = "已选择，点「保存」后生效。"
      }
    }
    // Keep what the user typed if the page appears again before it is saved.
    .onAppear {
      refines = VoiceRefinement.isEnabled
      skipsThinking = VoiceRefinement.skipsThinking
      refresh(fillFields: address.isEmpty && model.isEmpty)
    }
    .onDisappear {
      guard models == nil else { return }
      cancelRequest()
      key = ""
    }
    .onChange(of: scenePhase) { phase in
      if phase == .background {
        cancelRequest()
        key = ""
      }
    }
  }

  private func progress(_ title: String) -> some View {
    HStack {
      ProgressView()
      Text(title)
      Spacer()
      Button("取消", action: cancelRequest)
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
      modelsMessage = nil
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
    guard hasKey, !hasUnsavedChanges else { return }
    start(.test) {
      _ = try await AIClient.shared.perform(.polish, text: AIClient.connectionTestText)
      return { message = "连接成功" }
    }
  }

  private func fetchModels() {
    start(.models) {
      let names = try await AIClient.shared.models(address: address, key: key)
      return {
        modelsMessage = "共 \(names.count) 个模型"
        models = ModelList(names: names)
      }
    }
  }

  /// Runs one request at a time. The work returns what to do with its result, unless it was cancelled.
  private func start(_ kind: RequestKind, _ work: @escaping @MainActor () async throws -> Finish) {
    guard request == nil else { return }
    message = nil
    modelsMessage = nil
    running = kind
    request = Task { @MainActor in
      do {
        let finish = try await work()
        guard !Task.isCancelled else { return }
        finish()
      } catch {
        guard !Task.isCancelled else { return }
        if kind == .models { modelsMessage = text(for: error) } else { show(error) }
      }
      running = nil
      request = nil
    }
  }

  private func cancelRequest() {
    if running == .test { message = "已取消测试" }
    if running == .models { modelsMessage = "已取消获取" }
    request?.cancel()
    request = nil
    running = nil
  }

  private func show(_ error: any Error) {
    message = text(for: error)
  }

  private func text(for error: any Error) -> String {
    (error as? AIError)?.message ?? AIError.settingsUnavailable.message
  }
}

private struct AIModelPicker: View {
  let names: [String]
  let current: String
  let choose: (String) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var search = ""

  private var shown: [String] {
    let text = search.trimmingCharacters(in: .whitespaces)
    return text.isEmpty ? names : names.filter { $0.localizedCaseInsensitiveContains(text) }
  }

  var body: some View {
    NavigationView {
      List(shown, id: \.self) { name in
        Button {
          choose(name)
          dismiss()
        } label: {
          HStack {
            Text(name).foregroundColor(.primary)
            Spacer()
            if name == current { Image(systemName: "checkmark") }
          }
        }
        .accessibilityAddTraits(name == current ? .isSelected : [])
      }
      .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索模型")
      .textInputAutocapitalization(.never)
      .autocorrectionDisabled()
      .navigationTitle("选择模型")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("取消") { dismiss() }
        }
      }
    }
    .navigationViewStyle(.stack)
  }
}
