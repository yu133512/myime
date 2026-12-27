import Foundation

/// The AI settings as a file for another MyIME user, on iOS or Android (see shared/ai/README.md).
/// The key is plain text in it, so it is only included when the user asks for that.
public struct AIConfigFile: Equatable, Sendable {
  public static let name = "MyIME-AI配置.json"
  static let sizeLimit = 16 * 1024
  private static let format = "myime-ai-config"
  private static let version = 1
  private static let modelLimit = 200

  public let settings: AISettings
  public let key: String?

  private struct Content: Codable {
    let format: String
    let version: Int
    let address: String
    let model: String
    let key: String?
  }

  init(settings: AISettings, key: String?) {
    self.settings = settings
    self.key = key
  }

  /// Everything in the file comes from someone else, so it is checked before it is shown or saved.
  public init(data: Data) throws {
    guard data.count <= Self.sizeLimit else { throw AIError.invalidConfig }
    let mark = Data([0xEF, 0xBB, 0xBF])
    let json = data.starts(with: mark) ? Data(data.dropFirst(mark.count)) : data
    guard let content = try? JSONDecoder().decode(Content.self, from: json),
          content.format == Self.format, content.version == Self.version
    else { throw AIError.invalidConfig }

    let model = content.model.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !model.isEmpty, model.utf16.count <= Self.modelLimit,
          !model.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    else { throw AIError.invalidConfig }
    let key = content.key?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    try AISettingsStore.validateKey(key)
    let address = try AIEndpoint(content.address).base.absoluteString
    self.init(settings: AISettings(address: address, model: model), key: key.isEmpty ? nil : key)
  }

  public init(contentsOf file: URL) throws {
    let accessed = file.startAccessingSecurityScopedResource()
    defer { if accessed { file.stopAccessingSecurityScopedResource() } }
    guard let handle = try? FileHandle(forReadingFrom: file) else { throw AIError.invalidConfig }
    defer { try? handle.close() }
    guard let data = try? handle.read(upToCount: Self.sizeLimit + 1) else { throw AIError.invalidConfig }
    try self.init(data: data)
  }

  public func encoded() throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return try encoder.encode(Content(
      format: Self.format, version: Self.version, address: settings.address, model: settings.model, key: key
    ))
  }

  /// Writes the file into a directory of its own, which the caller deletes after sharing.
  public func writeForSharing() throws -> URL {
    let files = FileManager.default
    let directory = files.temporaryDirectory.appendingPathComponent("myime-share-\(UUID().uuidString)", isDirectory: true)
    do {
      try files.createDirectory(at: directory, withIntermediateDirectories: false)
      let file = directory.appendingPathComponent(Self.name)
      try encoded().write(to: file)
      return file
    } catch {
      try? files.removeItem(at: directory)
      throw AIError.settingsUnavailable
    }
  }
}
