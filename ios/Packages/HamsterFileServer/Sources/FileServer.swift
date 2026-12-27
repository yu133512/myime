//
//  FileServer.swift
//
//  Created by morse on 8/3/2023.
//
import Foundation
import GCDWebServers
import ZIPFoundation

public class FileServer {
  public static let userName = "myime"

  private let port: Int
  private let paths: PublicFilePaths
  private var isRunning: Bool = false
  private let server: GCDWebServer
  private var staticBundle: Bundle?

  public init(port: Int, publicDirectory: URL) {
    self.port = port
    self.paths = PublicFilePaths(root: publicDirectory)
    self.server = GCDWebServer()

    // 服务端 HTML
    let bundle = Bundle.module
    if let bundlePath = bundle.path(forResource: "FileServer", ofType: "bundle") {
      staticBundle = Bundle(path: bundlePath)
    }
  }

  /// A password for one run of the server, without letters and digits that look alike.
  public static func makePassword() -> String {
    String((0 ..< 8).map { _ in "abcdefghjkmnpqrstuvwxyz23456789".randomElement()! })
  }

  /// Every request, the page itself included, needs `userName` and the password.
  /// Digest access keeps the password from being readable on the Wi-Fi.
  public func start(password: String) throws {
    server.removeAllHandlers()

    // index page
    if let staticBundle = staticBundle, let path = staticBundle.path(forResource: "index", ofType: "html") {
      // 服务端资源
      server.addGETHandler(forBasePath: "/", directoryPath: staticBundle.resourcePath!, indexFilename: nil, cacheAge: 3600, allowRangeRequests: false)
      server.addHandler(forMethod: "GET", path: "/", request: GCDWebServerRequest.self, processBlock: { _ in
        GCDWebServerDataResponse(htmlTemplate: path, variables: [:])
      })
    }

    // files 开头的 URL 需要重定向
    server.addHandler(forMethod: "GET", pathRegex: "/files/*", request: GCDWebServerRequest.self, processBlock: { _ in
      GCDWebServerResponse(redirect: URL(string: "/")!, permanent: false)
    })

    // 容量信息
    server.addHandler(forMethod: "GET", pathRegex: "/api/usage/*", request: GCDWebServerRequest.self, processBlock: { [unowned self] req in
      guarded(req, usageHandler)
    })

    // 资源信息
    server.addHandler(forMethod: "GET", pathRegex: "/api/resources/*", request: GCDWebServerRequest.self, processBlock: { [unowned self] req in
      guarded(req, resourcesHandler)
    })

    // 上传
    server.addHandler(forMethod: "POST", pathRegex: "/api/resources/*", request: GCDWebServerDataRequest.self, processBlock: { [unowned self] req in
      guarded(req, uploadFileHandler)
    })
    server.addHandler(forMethod: "POST", pathRegex: "/api/tus/*", request: GCDWebServerDataRequest.self, processBlock: { [unowned self] req in
      guarded(req, uploadFileHandler)
    })
    server.addHandler(forMethod: "HEAD", pathRegex: "/api/tus/*", request: GCDWebServerDataRequest.self, processBlock: { [unowned self] req in
      guarded(req, tusHeadHandler)
    })
    server.addHandler(forMethod: "GET", pathRegex: "/api/tus/*", request: GCDWebServerDataRequest.self, processBlock: { [unowned self] req in
      guarded(req, tusHeadHandler)
    })
    server.addHandler(forMethod: "PATCH", pathRegex: "/api/tus/*", request: GCDWebServerDataRequest.self, processBlock: { [unowned self] req in
      guarded(req, tusPatchHandler)
    })

    // 下载
    server.addHandler(forMethod: "GET", pathRegex: "/api/raw/*", request: GCDWebServerDataRequest.self, processBlock: { [unowned self] req in
      guarded(req, download)
    })

    // 删除
    server.addHandler(forMethod: "DELETE", pathRegex: "/api/resources/*", request: GCDWebServerRequest.self, processBlock: { [unowned self] req in
      guarded(req, deleteFileHandler)
    })

    try server.start(options: [
      GCDWebServerOption_Port: UInt(port),
      GCDWebServerOption_ServerName: "MyIME",
      GCDWebServerOption_AuthenticationMethod: GCDWebServerAuthenticationMethod_DigestAccess,
      GCDWebServerOption_AuthenticationAccounts: [Self.userName: password],
    ])
  }

  /// GCDWebServer looks up the password of a user name it does not know, gets nothing
  /// and goes on with the text "(null)", which lets anyone in. Only our name may pass.
  private func guarded(
    _ req: GCDWebServerRequest, _ handler: (GCDWebServerRequest) -> GCDWebServerResponse?
  ) -> GCDWebServerResponse? {
    let header = req.headers["Authorization"]?.lowercased() ?? ""
    let isOurs = header.components(separatedBy: "username").count == 2
      && header.contains("username=\"\(Self.userName)\"")
    return isOurs ? handler(req) : GCDWebServerResponse(statusCode: 401)
  }

  /// The port in use, which the system picks when the server was created with 0.
  var activePort: UInt { server.port }

  public func shutdown() {
    guard server.isRunning else { return }
    server.stop()
  }

  /// 容量信息
  func usageHandler(_ req: GCDWebServerRequest) -> GCDWebServerResponse? {
    guard let path = paths.routeSuffix(req.path, prefix: "/api/usage"),
          let documentsDirectory = paths.resolve(routePath: path) else {
      return GCDWebServerResponse(statusCode: 403)
    }
    var response = DirectoryUsageResponse()
    do {
      let fsInfo = try FileManager.default.attributesOfFileSystem(forPath: documentsDirectory.path)
      if let totalSize = fsInfo[.systemSize] as? NSNumber {
        response.total = totalSize.uintValue
      }
      if let freeSize = fsInfo[.systemFreeSize] as? NSNumber {
        response.used = response.total - freeSize.uintValue
      }
      let data = try JSONEncoder().encode(response)
      return GCDWebServerDataResponse(data: data, contentType: "application/json")
    } catch {
      print(error.localizedDescription)
    }
    return nil
  }

  /// 资源信息
  func resourcesHandler(_ req: GCDWebServerRequest) -> GCDWebServerResponse? {
    guard let path = paths.routeSuffix(req.path, prefix: "/api/resources"),
          let directory = paths.item(routePath: path) else {
      return GCDWebServerResponse(statusCode: 403)
    }
    let documentsDirectory = directory.url
    var response: DirectoryResourcesResponse?
    do {
      response = try? DirectoryResourcesResponse(documentsDirectory)
      response?.name = documentsDirectory.lastPathComponent
      response?.path = path
      response?.isDir = true

      let directoryContent = try paths.children(of: directory).map(\.url)

      let items = try directoryContent
        .sorted(by: { $0.path < $1.path })
        .map {
          var dir = try DirectoryResourcesResponse($0)
          dir.path = response?.path ?? "" + dir.name
          return dir
        }

      let numFiles = items.reduce(UInt(0)) { $0 + ($1.isDir ? 0 : 1) }
      response?.numDirs = UInt(directoryContent.count) - numFiles
      response?.numFiles = numFiles
      response?.items = items
      response?.sorting = DirectorySortBy(by: "name", asc: false)

      let data = try JSONEncoder().encode(response)
      return GCDWebServerDataResponse(data: data, contentType: "application/json")
    } catch {
      print(error.localizedDescription)
    }
    return nil
  }

  /// 上传文件
  func uploadFileHandler(_ req: GCDWebServerRequest) -> GCDWebServerResponse? {
    let override: Bool = (req.query?["override"] ?? "false") == "true"

    let prefix = req.path.hasPrefix("/api/tus") ? "/api/tus" : "/api/resources"
    guard let path = paths.routeSuffix(req.path, prefix: prefix),
          let fileURL = paths.resolve(routePath: path) else {
      return GCDWebServerResponse(statusCode: 403)
    }

    do {
      // just create directory
      if path.isEmpty || path.hasSuffix("/") {
        try FileManager.default.createDirectory(at: fileURL, withIntermediateDirectories: true)
        return GCDWebServerDataResponse(jsonObject: [:])
      }

      let directoryURL = fileURL.deletingLastPathComponent()
      if !FileManager.default.fileExists(atPath: directoryURL.path) {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
      }

      if FileManager.default.fileExists(atPath: fileURL.path) {
        if override {
          try FileManager.default.removeItem(at: fileURL)
        } else {
          return GCDWebServerDataResponse(jsonObject: [:])
        }
      }

      guard req.hasBody() else { return GCDWebServerDataResponse(jsonObject: [:]) }

      if let req = req as? GCDWebServerDataRequest {
        try req.data.write(to: fileURL)
      }
    } catch {
      print("upload write data error: \(error.localizedDescription)")
    }
    return GCDWebServerDataResponse(jsonObject: [:])
  }

  func tusHeadHandler(_ req: GCDWebServerRequest) -> GCDWebServerResponse? {
    guard let path = paths.routeSuffix(req.path, prefix: "/api/tus"),
          let fileURL = paths.resolve(routePath: path) else {
      return GCDWebServerResponse(statusCode: 403)
    }
    var offset = 0
    if FileManager.default.fileExists(atPath: fileURL.path), let attributeInfo = try? FileManager.default.attributesOfItem(atPath: fileURL.path) {
      offset = attributeInfo[FileAttributeKey.size] as? Int ?? 0
    }

    let response = GCDWebServerResponse(statusCode: 200)
    response.setValue("no-store", forAdditionalHeader: "Cache-Control")
    response.setValue("\(offset)", forAdditionalHeader: "Upload-Offset")
    response.setValue("-1", forAdditionalHeader: "Upload-Length")
    return response
  }

  func tusPatchHandler(_ req: GCDWebServerRequest) -> GCDWebServerResponse? {
    guard let path = paths.routeSuffix(req.path, prefix: "/api/tus"),
          let fileURL = paths.resolve(routePath: path) else {
      return GCDWebServerResponse(statusCode: 403)
    }
    let contentType = req.headers["Content-Type"] ?? ""
    guard contentType == "application/offset+octet-stream" else { return GCDWebServerResponse(statusCode: 415) }
    guard let offset = req.headers["Upload-Offset"], var offsetHeader = UInt64(offset) else { return GCDWebServerResponse(statusCode: 400) }

    do {
      // just create directory
      if path.isEmpty || path.hasSuffix("/") {
        try FileManager.default.createDirectory(at: fileURL, withIntermediateDirectories: true)
        return GCDWebServerDataResponse(jsonObject: [:])
      }

      let directoryURL = fileURL.deletingLastPathComponent()
      if !FileManager.default.fileExists(atPath: directoryURL.path) {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
      }

      guard req.hasBody() else { return GCDWebServerDataResponse(jsonObject: [:]) }

      if let req = req as? GCDWebServerDataRequest {
        if FileManager.default.fileExists(atPath: fileURL.path) {
          let fileHandle = try FileHandle(forWritingTo: fileURL)
          let fileOffset = try fileHandle.seekToEnd()
          if fileOffset != offsetHeader {
            return GCDWebServerResponse(statusCode: 409)
          }
          try fileHandle.write(contentsOf: req.data)
          offsetHeader = try fileHandle.seekToEnd()
          try fileHandle.close()
        } else {
          try req.data.write(to: fileURL)
        }
      }

      let response = GCDWebServerResponse(statusCode: 204)
      response.setValue("no-store", forAdditionalHeader: "Cache-Control")
      response.setValue("\(offsetHeader)", forAdditionalHeader: "Upload-Offset")
      response.setValue("-1", forAdditionalHeader: "Upload-Length")
      return response
    } catch {
      print("patch file error: \(error.localizedDescription)")
      return GCDWebServerResponse(statusCode: 500)
    }
  }

  /// 文件下载
  func download(_ req: GCDWebServerRequest) -> GCDWebServerResponse? {
    guard let path = paths.routeSuffix(req.path, prefix: "/api/raw"),
          let items = paths.downloadItems(routePath: path, names: req.query?["files"]) else {
      return GCDWebServerResponse(statusCode: 403)
    }
    let fm = FileManager()

    do {
      // this will hold the URL of the zip file
      let archiveUrl = try URL(
        fileURLWithPath: fm.url(
          for: .cachesDirectory,
          in: .userDomainMask,
          appropriateFor: paths.root,
          create: true
        )
        .path
      )
      .appendingPathComponent("export.zip", isDirectory: false)

      // 检测文件是否存在
      if fm.fileExists(atPath: archiveUrl.path) {
        try fm.removeItem(at: archiveUrl)
      }

      try paths.makeArchive(items: items, at: archiveUrl)

      return GCDWebServerFileResponse(file: archiveUrl.path)
    } catch {
      print("download file error: \(error.localizedDescription)")
    }
    return nil
  }

  func deleteFileHandler(_ req: GCDWebServerRequest) -> GCDWebServerResponse? {
    guard let path = paths.routeSuffix(req.path, prefix: "/api/resources"),
          let fileURL = paths.resolve(routePath: path, allowRoot: false) else {
      return GCDWebServerResponse(statusCode: 403)
    }
    do {
      try FileManager.default.removeItem(at: fileURL)
    } catch {
      print("delete file error: \(error.localizedDescription)")
      return GCDWebServerResponse(statusCode: 500)
    }

    return GCDWebServerResponse(statusCode: 200)
  }
}

struct DirectoryUsageResponse: Codable {
  var used: UInt = 0
  var total: UInt = 0
}

struct DirectorySortBy: Codable {
  var by = "name"
  var asc = false
}

struct DirectoryResourcesResponse: Codable {
  var path = ""
  var name = ""
  var size: UInt64 = 0
  var `extension` = ""
  var modified: String = ""
  var mode: UInt64 = 0
  var isDir: Bool = true
  var isSymlink: Bool = false
  var type = ""
  var numDirs: UInt?
  var numFiles: UInt?
  var sorting: DirectorySortBy?
  var items: [DirectoryResourcesResponse]?

  init(_ directory: URL) throws {
    let fileInfos = try directory.resourceValues(forKeys: [
      .contentModificationDateKey,
      .fileSizeKey,
      .isDirectoryKey,
      .isSymbolicLinkKey,
      .fileResourceTypeKey,
      .contentModificationDateKey,
    ])

    name = directory.lastPathComponent
    path = directory.path
    self.extension = directory.pathExtension.isEmpty ? "" : "." + directory.pathExtension

    if let modificationDate = fileInfos.contentModificationDate {
      modified = ISO8601DateFormatter().string(from: modificationDate)
    }

    if let fileSize = fileInfos.fileSize {
      size = UInt64(fileSize)
    }

    let fileAttr = try FileManager.default.attributesOfItem(atPath: directory.path)
    if let permissions = fileAttr[FileAttributeKey.posixPermissions] {
      mode = permissions as! UInt64
    }

    isDir = fileInfos.isDirectory == true
    isSymlink = fileInfos.isSymbolicLink == true
    if let fileResourceType = fileInfos.fileResourceType {
      switch fileResourceType {
      case .directory:
        type = ""
      case .regular:
        type = "text"
      case .blockSpecial:
        type = "blob"
      default:
        type = ""
      }
    }
  }
}

extension PublicFilePaths {
  func makeArchive(items: [Item], at archiveURL: URL) throws {
    let archive = try Archive(url: archiveURL, accessMode: .create)
    for item in items {
      try addArchiveItem(item, path: item.url.lastPathComponent, to: archive)
    }
  }

  private func addArchiveItem(_ item: Item, path: String, to archive: Archive) throws {
    guard let url = revalidate(item) else { return }
    let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
    guard values.isDirectory == true || values.isRegularFile == true else { return }
    try archive.addEntry(with: path, fileURL: url)
    if values.isDirectory == true {
      for child in try children(of: item) {
        try addArchiveItem(child, path: path + "/" + child.url.lastPathComponent, to: archive)
      }
    }
  }
}
