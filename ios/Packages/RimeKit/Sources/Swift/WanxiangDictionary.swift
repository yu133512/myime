import Foundation
import HamsterKit

/// Operates on an isolated user directory with no Rime session attached.
public enum WanxiangDictionary {
  public static func transfer(
    workspace: URL, shared: URL, incoming: URL?, installationID: String? = nil
  ) throws -> URL {
    let rime = Rime.shared
    let files = FileManager.default
    let database = workspace.appendingPathComponent(WanxiangSnapshot.database)
    return try rime.withDictionaryWorkspace(shared: shared, user: workspace, installationID: installationID) {
      func backup() throws -> URL {
        let api = rime.API()
        guard let path = api.userDictionarySnapshotDirectory() else {
          throw WanxiangSnapshot.Problem("无法读取万象词库")
        }
        let dir = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath()
        let sync = workspace.appendingPathComponent("sync", isDirectory: true).resolvingSymlinksInPath()
        guard dir.path.hasPrefix(sync.path + "/") else {
          throw WanxiangSnapshot.Problem("临时词库目录无效")
        }
        let snapshot = dir.appendingPathComponent(WanxiangSnapshot.filename)
        if files.fileExists(atPath: snapshot.path) { try files.removeItem(at: snapshot) }
        guard api.backupUserDictionary("wanxiang") else {
          throw WanxiangSnapshot.Problem("无法读取万象词库")
        }
        return snapshot
      }

      guard let incoming else {
        guard files.fileExists(atPath: database.path) else {
          throw WanxiangSnapshot.Problem("还没有可导出的万象词条")
        }
        let snapshot = try backup()
        try WanxiangSnapshot.validate(WanxiangSnapshot.read(snapshot))
        return snapshot
      }

      // The native restore can skip a failed write. Verify all keys and their
      // commit counts before the caller can publish the staged database.
      var imported: [Data: Int32] = [:]
      try WanxiangSnapshot.validate(WanxiangSnapshot.read(incoming)) { key, commits in
        imported[Data(key.utf8)] = commits
      }
      var expected: [Data: Int32] = [:]
      if files.fileExists(atPath: database.path) {
        try WanxiangSnapshot.validate(Data(contentsOf: backup()), bounded: false) { key, commits in
          expected[Data(key.utf8)] = commits
        }
      }
      for (key, incomingCount) in imported {
        let localCount = expected[key] ?? 0
        expected[key] = abs(incomingCount) > abs(localCount) ? incomingCount : localCount
      }
      guard rime.API().restoreUserDictionary(incoming.path) else {
        throw WanxiangSnapshot.Problem("万象词库合并失败")
      }
      let result = try backup()
      var unexpected = false
      try WanxiangSnapshot.validate(Data(contentsOf: result), bounded: false) { key, commits in
        if expected.removeValue(forKey: Data(key.utf8)) != commits { unexpected = true }
      }
      guard !unexpected, expected.isEmpty else { throw WanxiangSnapshot.Problem("万象词库写入不完整") }
      return result
    }
  }
}
