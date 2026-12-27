import Foundation

/// Keeps the setting and the habits in the shared container on this device only.
/// Without full access the keyboard cannot write there, so habits last until it closes.
public final class AssociationStore {
  public static let didChangeNotification = "app.myime.ios.association-changed"
  private static let enabledKey = "associationEnabled"

  private let directory: URL?
  private let defaults: UserDefaults

  public convenience init() {
    let container = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: HamsterConstants.appGroupName
    )
    self.init(directory: container?.appendingPathComponent("Association", isDirectory: true), defaults: .hamster)
  }

  public init(directory: URL?, defaults: UserDefaults) {
    self.directory = directory
    self.defaults = defaults
  }

  public var isEnabled: Bool {
    get { defaults.object(forKey: Self.enabledKey) as? Bool ?? true }
    set {
      defaults.set(newValue, forKey: Self.enabledKey)
      DarwinNotification.post(Self.didChangeNotification)
    }
  }

  private var file: URL? { directory?.appendingPathComponent("habits.tsv") }

  public func load() -> AssociationHabits {
    guard let file, let text = try? String(contentsOf: file, encoding: .utf8) else { return AssociationHabits() }
    return AssociationHabits(text: text)
  }

  public func save(_ habits: AssociationHabits) throws {
    guard var directory, let file else { throw CocoaError(.fileNoSuchFile) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [
      .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication,
    ])
    // Excluding the directory also covers the file, which every save replaces.
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try directory.setResourceValues(values)
    try Data(habits.text.utf8).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }

  public func clear() throws {
    if let file, FileManager.default.fileExists(atPath: file.path) {
      try FileManager.default.removeItem(at: file)
    }
    DarwinNotification.post(Self.didChangeNotification)
  }
}
