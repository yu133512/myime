//
//  InputSchemaViewModel.swift
//  Hamster
//
//  Created by morse on 2023/6/13.
//
import Combine
import HamsterKeyboardKit
import HamsterKit
import HamsterUIKit
import OSLog
import ProgressHUD
import RimeKit
import UIKit

public class InputSchemaViewModel {
  // MARK: properties

  public enum PresentType {
    case documentPicker
    case remoteInputSchema
    case remoteGrammarModel
  }

  public enum InstallType {
    case replace
    case overwrite
  }

  public let rimeContext: RimeContext

  private let remoteDownloadStateSubject = CurrentValueSubject<RemoteDownloadState, Never>(.idle)
  public var remoteDownloadStatePublisher: AnyPublisher<RemoteDownloadState, Never> {
    remoteDownloadStateSubject.eraseToAnyPublisher()
  }
  public var currentRemoteDownloadState: RemoteDownloadState {
    remoteDownloadStateSubject.value
  }

  @MainActor
  private var activeRemoteDownloadService: RemoteResourceDownloadService?

  @MainActor
  private var isRemoteOperationInProgress = false

  public let reloadTableStateSubject = PassthroughSubject<Bool, Never>()
  public var reloadTableStatePublisher: AnyPublisher<Bool, Never> {
    reloadTableStateSubject.eraseToAnyPublisher()
  }

  /// 注意: 这是私有属性，在 View 中订阅上面的 presentDocumentPickerPublisher 响应是否打开文档View
  /// 而在 ViewModel 内部使用 presentDocumentPickerSubject 发布状态
  private let presentDocumentPickerSubject = PassthroughSubject<PresentType, Never>()
  public var presentDocumentPickerPublisher: AnyPublisher<PresentType, Never> {
    presentDocumentPickerSubject.eraseToAnyPublisher()
  }

  // MARK: methods

  public init(rimeContext: RimeContext) {
    self.rimeContext = rimeContext
  }
}

// MARK: - 本地方案管理

extension InputSchemaViewModel {
  func inputSchemaMenus() -> UIMenu {
    let barButtonMenu = UIMenu(title: "", children: [
      UIAction(
        title: "导入方案",
        image: UIImage(systemName: "square.and.arrow.down"),
        handler: { [unowned self] _ in self.presentDocumentPickerSubject.send(.documentPicker) }
      ),
      UIAction(
        title: "方案下载",
        image: UIImage(systemName: "arrow.down.circle"),
        handler: { [unowned self] _ in self.presentDocumentPickerSubject.send(.remoteInputSchema) }
      ),
      UIAction(
        title: "下载语法模型",
        image: UIImage(systemName: "arrow.down.doc"),
        handler: { [unowned self] _ in self.presentDocumentPickerSubject.send(.remoteGrammarModel) }
      ),
    ])
    return barButtonMenu
  }

  /// 取消当前进行中的远程下载任务（解压/部署阶段不响应取消）
  @MainActor
  public func cancelActiveRemoteDownload() {
    activeRemoteDownloadService?.cancel()
  }

  /// 下载远程输入方案并安装部署（支持万象 Pure、雾凇拼音等第三方源）
  @MainActor
  public func downloadAndInstallRemoteInputSchema(
    _ item: RemoteResourceItem,
    installType: InstallType
  ) async {
    guard !isRemoteOperationInProgress else {
      ProgressHUD.banner("提示", "当前已有下载任务正在进行中", delay: 2)
      return
    }
    isRemoteOperationInProgress = true
    let downloader = RemoteResourceDownloadService()
    activeRemoteDownloadService = downloader
    remoteDownloadStateSubject.send(
      .downloading(name: item.name, progress: nil, bytesWritten: 0, bytesExpected: NSURLSessionTransferSizeUnknown)
    )
    defer {
      activeRemoteDownloadService = nil
      isRemoteOperationInProgress = false
      remoteDownloadStateSubject.send(.idle)
    }

    do {
      let downloaded = try await downloader.download(item: item) { [weak self] progress, written, expected in
        DispatchQueue.main.async {
          self?.remoteDownloadStateSubject.send(
            .downloading(name: item.name, progress: progress, bytesWritten: written, bytesExpected: expected)
          )
        }
      }
      // 下载完成进入解压部署阶段，清空 activeRemoteDownloadService 以防止中途取消
      activeRemoteDownloadService = nil
      remoteDownloadStateSubject.send(.processing(message: "方案导入中……"))
      await importZipFile(fileURL: downloaded.localURL, replace: installType == .replace, removeSource: true)
    } catch RemoteResourceDownloadService.DownloadError.cancelled {
      Logger.statistics.info("remote input schema download cancelled: \(item.name)")
      ProgressHUD.banner("提示", "已取消下载", delay: 1.5)
    } catch {
      Logger.statistics.error("download remote input schema error: \(error.localizedDescription)")
      ProgressHUD.failed(error.localizedDescription, interaction: false, delay: 3)
    }
  }

  /// 下载远程语法模型（如 wanxiang-lts-zh-hans.gram）到当前 Rime 用户目录根目录
  @MainActor
  public func downloadAndInstallGrammarModel(_ item: RemoteResourceItem) async {
    guard !isRemoteOperationInProgress else {
      ProgressHUD.banner("提示", "当前已有下载任务正在进行中", delay: 2)
      return
    }
    isRemoteOperationInProgress = true
    let downloader = RemoteResourceDownloadService()
    activeRemoteDownloadService = downloader
    remoteDownloadStateSubject.send(
      .downloading(name: item.name, progress: nil, bytesWritten: 0, bytesExpected: NSURLSessionTransferSizeUnknown)
    )
    defer {
      activeRemoteDownloadService = nil
      isRemoteOperationInProgress = false
      remoteDownloadStateSubject.send(.idle)
    }

    do {
      let downloaded = try await downloader.download(item: item) { [weak self] progress, written, expected in
        DispatchQueue.main.async {
          self?.remoteDownloadStateSubject.send(
            .downloading(name: item.name, progress: progress, bytesWritten: written, bytesExpected: expected)
          )
        }
      }
      defer { try? FileManager.default.removeItem(at: downloaded.localURL) }

      activeRemoteDownloadService = nil
      remoteDownloadStateSubject.send(.processing(message: "正在保存语法模型……"))
      ProgressHUD.animate("正在保存语法模型……", AnimationType.circleRotateChase, interaction: false)
      let preferredName = RemoteGrammarModelFileNameResolver.preferredFileName(from: item.downloadURL)
      let fileName = RemoteGrammarModelFileNameResolver.resolvedFileName(
        preferredFileName: preferredName,
        suggestedFilename: downloaded.suggestedFilename,
        fallbackName: item.name
      )
      try await FileManager.default.installGrammarModel(
        from: downloaded.localURL,
        into: FileManager.sandboxUserDataDirectory,
        fileName: fileName
      )
      ProgressHUD.success("下载成功，请重新部署生效", interaction: false, delay: 2)
    } catch RemoteResourceDownloadService.DownloadError.cancelled {
      Logger.statistics.info("remote grammar model download cancelled: \(item.name)")
      ProgressHUD.banner("提示", "已取消下载", delay: 1.5)
    } catch {
      Logger.statistics.error("download grammar model error: \(error.localizedDescription)")
      ProgressHUD.failed(error.localizedDescription, interaction: false, delay: 3)
    }
  }

  /// 选择 InputSchema
  func checkboxForInputSchema(_ schema: RimeSchema) async throws {
    let selectSchemas = rimeContext.selectSchemas
    if !selectSchemas.contains(schema) {
      rimeContext.appendSelectSchema(schema)
    } else {
      if selectSchemas.count == 1 {
        throw "需要保留至少一个输入方案。"
      }
      rimeContext.removeSelectSchema(schema)
    }
    reloadTableStateSubject.send(true)
  }

  /// 导入zip文件
  public func importZipFile(fileURL: URL, replace: Bool = false, removeSource: Bool = false) async {
    Logger.statistics.debug("file.fileName: \(fileURL.path)")
    defer {
      if removeSource { try? FileManager.default.removeItem(at: fileURL) }
    }

    await ProgressHUD.animate("方案导入中……", AnimationType.circleRotateChase, interaction: false)
    do {
      // 解压方案（自动处理外层包裹目录，例如 GitHub 归档包 `rime-ice-main/`）
      try await FileManager.default.extractInputSchemaArchive(
        fileURL,
        to: FileManager.sandboxUserDataDirectory,
        replace: replace
      )

      var hamsterConfiguration = HamsterAppDependencyContainer.shared.configuration

      await ProgressHUD.animate("方案部署中……", interaction: false)
      try rimeContext.deployment(configuration: &hamsterConfiguration)

      HamsterAppDependencyContainer.shared.configuration = hamsterConfiguration

      // 发布
      reloadTableStateSubject.send(true)
      await ProgressHUD.success("导入成功", interaction: false, delay: 1.5)
    } catch {
      Logger.statistics.debug("zip \(error)")
      await ProgressHUD.failed("导入Zip文件失败, \(error.localizedDescription)")
    }
  }
}
