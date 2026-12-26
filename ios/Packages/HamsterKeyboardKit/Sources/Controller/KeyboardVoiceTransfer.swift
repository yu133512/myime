import Foundation

enum KeyboardVoiceTransfer {
  static func begin(
    hasFullAccess: Bool,
    beforeRequest: () -> Void,
    request: () throws -> Void
  ) rethrows -> Bool {
    guard hasFullAccess else { return false }
    beforeRequest()
    try request()
    return true
  }

  static func take(
    hasFullAccess: Bool,
    isSecure: Bool,
    isHostActive: Bool,
    result: () throws -> String?
  ) rethrows -> String? {
    guard hasFullAccess, !isSecure, isHostActive else { return nil }
    return try result()
  }
}
