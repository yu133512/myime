import Foundation
import Security

public struct AISettings: Codable, Equatable, Sendable {
  public let address: String
  public let model: String

  public init(address: String, model: String) {
    self.address = address
    self.model = model
  }
}

public struct AISettingsStatus: Sendable {
  public let settings: AISettings?
  public let hasKey: Bool
}

protocol AIKeychain {
  func read(host: String) throws -> String?
  func write(_ key: String, host: String) throws
  func delete(host: String) throws
}

private struct SharedAIKeychain: AIKeychain {
  private func query(host: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrAccessGroup as String: HamsterConstants.appGroupName,
      kSecAttrService as String: HamsterConstants.appURL + "/ai",
      kSecAttrAccount as String: host,
      kSecAttrSynchronizable as String: false,
    ]
  }

  func read(host: String) throws -> String? {
    var request = query(host: host)
    request[kSecReturnData as String] = true
    request[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(request as CFDictionary, &item)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess else { throw AIError.keychain(status) }
    guard let data = item as? Data, let key = String(data: data, encoding: .utf8), !key.isEmpty
    else { throw AIError.keychain(errSecDecode) }
    return key
  }

  func write(_ key: String, host: String) throws {
    let request = query(host: host)
    let attributes: [String: Any] = [
      kSecValueData as String: Data(key.utf8),
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]
    var status = SecItemUpdate(request as CFDictionary, attributes as CFDictionary)
    if status == errSecItemNotFound {
      status = SecItemAdd(request.merging(attributes) { _, new in new } as CFDictionary, nil)
    }
    guard status == errSecSuccess else { throw AIError.keychain(status) }
  }

  func delete(host: String) throws {
    let status = SecItemDelete(query(host: host) as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else { throw AIError.keychain(status) }
  }
}

public struct AISettingsStore {
  public static let route = HamsterConstants.appURL + "/ai"

  private let directory: URL?
  private let keychain: any AIKeychain

  public init() {
    self.init(directory: FileManager.default
      .containerURL(forSecurityApplicationGroupIdentifier: HamsterConstants.appGroupName)?
      .appendingPathComponent("AI", isDirectory: true), keychain: SharedAIKeychain())
  }

  init(directory: URL?, keychain: any AIKeychain) {
    self.directory = directory
    self.keychain = keychain
  }

  public func status() throws -> AISettingsStatus {
    guard let settings = try load() else { return .init(settings: nil, hasKey: false) }
    let host = try AIEndpoint(settings.address).host
    let hasKey = try keychain.read(host: host) != nil
    return AISettingsStatus(settings: settings, hasKey: hasKey)
  }

  // Returns true when the destination changed and the user needs to enter a new key.
  @discardableResult
  public func save(_ settings: AISettings, key: String) throws -> Bool {
    let endpoint = try AIEndpoint(settings.address)
    let model = settings.model.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !model.isEmpty else { throw AIError.notConfigured }

    let previous = try load()
    let oldHost = try previous.map { try AIEndpoint($0.address).host }
    let changedHost = oldHost.map { $0 != endpoint.host } ?? false
    let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
    if !changedHost, !trimmedKey.isEmpty { try Self.validateKey(trimmedKey) }

    if let oldHost, changedHost {
      try keychain.delete(host: oldHost)
      try keychain.delete(host: endpoint.host)
    }

    try prepareDirectory()
    var file = try settingsFile()
    // Exclude the parent before the atomic write. The replacement file also carries the flag.
    do {
      let normalized = AISettings(address: endpoint.base.absoluteString, model: model)
      try JSONEncoder().encode(normalized).write(to: file, options: .atomic)
      var resources = URLResourceValues()
      resources.isExcludedFromBackup = true
      try file.setResourceValues(resources)
    } catch {
      throw AIError.settingsUnavailable
    }

    if !changedHost, !trimmedKey.isEmpty {
      try keychain.write(trimmedKey, host: endpoint.host)
      do {
        guard let saved = try keychain.read(host: endpoint.host), saved.utf8.elementsEqual(trimmedKey.utf8)
        else { throw AIError.keychain(errSecDecode) }
      } catch {
        // Leave no unverified credential available for a future request.
        try keychain.delete(host: endpoint.host)
        throw error
      }
    }
    return changedHost
  }

  public func deleteKey() throws {
    guard let settings = try load() else { return }
    try keychain.delete(host: AIEndpoint(settings.address).host)
  }

  /// For sharing the saved settings with another person.
  public func export(includeKey: Bool) throws -> AIConfigFile {
    let key = try includeKey ? credentials().key : nil
    guard let settings = try load() else { throw AIError.notConfigured }
    return AIConfigFile(settings: settings, key: key)
  }

  /// Replaces the saved settings. Returns true when a key is still missing.
  public func importConfig(_ file: AIConfigFile) throws -> Bool {
    let key = file.key ?? ""
    if try save(file.settings, key: key), !key.isEmpty { try save(file.settings, key: key) }
    return try !status().hasKey
  }

  func credentials() throws -> (endpoint: AIEndpoint, model: String, key: String) {
    guard let settings = try load(), !settings.model.isEmpty else { throw AIError.notConfigured }
    let endpoint = try AIEndpoint(settings.address)
    guard let key = try keychain.read(host: endpoint.host) else { throw AIError.notConfigured }
    try Self.validateKey(key)
    return (endpoint, settings.model, key)
  }

  /// For fields that are not saved yet. The saved key only stands in for an empty one on its own host.
  func enteredCredentials(address: String, key: String) throws -> (endpoint: AIEndpoint, key: String) {
    let endpoint = try AIEndpoint(address)
    var usedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
    if usedKey.isEmpty {
      guard let settings = try load(), try AIEndpoint(settings.address).host == endpoint.host,
            let savedKey = try keychain.read(host: endpoint.host)
      else { throw AIError.keyMissing }
      usedKey = savedKey
    }
    try Self.validateKey(usedKey)
    return (endpoint, usedKey)
  }

  static func validateKey(_ key: String) throws {
    guard key.utf8.allSatisfy({ (33...126).contains($0) }) else { throw AIError.invalidKey }
  }

  private func prepareDirectory() throws {
    guard var directory else { throw AIError.settingsUnavailable }
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      var resources = URLResourceValues()
      resources.isExcludedFromBackup = true
      try directory.setResourceValues(resources)
    } catch {
      throw AIError.settingsUnavailable
    }
  }

  private func settingsFile() throws -> URL {
    guard let directory else { throw AIError.settingsUnavailable }
    return directory.appendingPathComponent("settings.json")
  }

  private func load() throws -> AISettings? {
    let file = try settingsFile()
    do {
      return try JSONDecoder().decode(AISettings.self, from: Data(contentsOf: file))
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
      return nil
    } catch {
      throw AIError.settingsUnavailable
    }
  }
}
