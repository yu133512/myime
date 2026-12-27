import Darwin
import Foundation

/// The keyboard holds the lease until it has finalized librime and flushed learning.
/// The lock file lives beside the directories that can be swapped.
public final class RimeDataAccess {
  private let descriptor: Int32

  private init(_ descriptor: Int32) {
    self.descriptor = descriptor
  }

  deinit { _ = Darwin.close(descriptor) }

  public static func acquire(at root: URL = FileManager.shareURL, create: Bool = true) throws -> RimeDataAccess {
    if create { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
    let path = root.appendingPathComponent(".myime-rime.lock").path
    let fd = path.withCString { Darwin.open($0, create ? O_CREAT | O_RDWR : O_RDONLY, mode_t(0o600)) }
    guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
      let code = errno
      _ = Darwin.close(fd)
      if code == EWOULDBLOCK { throw Busy() }
      throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }
    return RimeDataAccess(fd)
  }

  public struct Busy: LocalizedError {
    public var errorDescription: String? { "键盘正在使用词库，请收起键盘后重试。" }
  }

  public func withLease<T>(_ work: () throws -> T) rethrows -> T {
    try withExtendedLifetime(self, work)
  }

  /// Deployment and sync always carry over learned databases, including for
  /// installations that previously opted to overwrite additional dictionary files.
  public static func prepareUserData(
    from keyboard: URL, to sandbox: URL, overrideExtraDictionaries: Bool, copyExtraDictionaries: () throws -> Void
  ) throws {
    if !overrideExtraDictionaries { try copyExtraDictionaries() }
    try preserveUserDictionaries(from: keyboard, to: sandbox)
  }

  private static func preserveUserDictionaries(from keyboard: URL, to sandbox: URL) throws {
    let files = FileManager.default
    guard files.fileExists(atPath: keyboard.path) else { return }
    try copyUserDictionaries(try userDictionaries(in: keyboard), to: sandbox)
  }

  private static func userDictionaries(in directory: URL) throws -> [URL] {
    try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).filter {
      $0.pathExtension == "userdb" || $0.lastPathComponent.hasSuffix(".userdb.txt")
    }
  }

  private static func copyUserDictionaries(_ dictionaries: [URL], to directory: URL) throws {
    for source in dictionaries {
      let target = directory.appendingPathComponent(source.lastPathComponent)
      try replaceItem(copying: source, at: target)
    }
  }

  /// The caller holds the lease. Publish all restored databases with one swap,
  /// after the other throwing restore steps have completed.
  public static func restoreKeyboardUserDictionaries(
    from backup: URL, to keyboard: URL, restoreSandbox: () throws -> Void
  ) throws -> Bool {
    let dictionaries = try userDictionaries(in: backup)
    guard dictionaries.contains(where: { $0.pathExtension == "userdb" }) else {
      try restoreSandbox()
      return false
    }
    let files = FileManager.default
    let staging = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? files.removeItem(at: staging) }
    if files.fileExists(atPath: keyboard.path) {
      try files.copyItem(at: keyboard, to: staging)
    }
    try copyUserDictionaries(dictionaries, to: staging)
    try restoreSandbox()
    try replaceItem(copying: staging, at: keyboard)
    return true
  }

  /// Copy first, then use APFS's atomic swap. On failure the current item stays in place.
  public static func replaceItem(copying source: URL, at target: URL) throws {
    let files = FileManager.default
    let parent = target.deletingLastPathComponent()
    try files.createDirectory(at: parent, withIntermediateDirectories: true)
    var staging = parent.appendingPathComponent(".myime-rime-\(UUID().uuidString)", isDirectory: true)
    try files.createDirectory(at: staging, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: staging) }
    var resources = URLResourceValues()
    resources.isExcludedFromBackup = true
    try staging.setResourceValues(resources)
    let replacement = staging.appendingPathComponent(target.lastPathComponent)
    try files.copyItem(at: source, to: replacement)

    if files.fileExists(atPath: target.path) {
      let status = replacement.path.withCString { from in
        target.path.withCString { to in renameatx_np(AT_FDCWD, from, AT_FDCWD, to, UInt32(RENAME_SWAP)) }
      }
      guard status == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    } else {
      try files.moveItem(at: replacement, to: target)
    }
  }
}
