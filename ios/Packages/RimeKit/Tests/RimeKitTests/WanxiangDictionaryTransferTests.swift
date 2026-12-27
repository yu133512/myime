import Foundation
import HamsterKit
import RimeKit
import XCTest
import ZIPFoundation

final class WanxiangDictionaryTransferTests: XCTestCase {
  func testNativeMergePreservesEntriesAndCanRoundTrip() throws {
    let files = FileManager.default
    let iosRoot = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
    let sample = iosRoot.deletingLastPathComponent().appendingPathComponent("shared/dict/sample.userdb.txt")
    let original = try Data(contentsOf: sample)
    let resources = iosRoot.appendingPathComponent("Resources/SharedSupport")
    let sharedZip = resources.appendingPathComponent("SharedSupport.zip")
    let schemaZip = resources.appendingPathComponent("wanxiang-mini.zip")
    try XCTSkipUnless(files.fileExists(atPath: sharedZip.path) && files.fileExists(atPath: schemaZip.path),
                      "Run make schema to prepare the real Wanxiang engine fixture")

    let root = files.temporaryDirectory.appendingPathComponent("dict-sync-\(UUID().uuidString)")
    let rime = Rime.shared
    defer {
      rime.shutdown()
      try? files.removeItem(at: root)
    }

    func directory(_ name: String) throws -> URL {
      let url = root.appendingPathComponent(name)
      try files.createDirectory(at: url, withIntermediateDirectories: true)
      return url
    }

    let shared = try directory("shared")
    let device = try directory("device")
    let secondDevice = try directory("second-device")
    let exchange = try directory("exchange")
    try files.unzipItem(at: sharedZip, to: shared, pathEncoding: .utf8)
    for user in [device, secondDevice] {
      try files.unzipItem(at: schemaZip, to: user, pathEncoding: .utf8)
      rime.start(Rime.createTraits(sharedSupportDir: shared.path, userDataDir: user.path),
                 maintenance: true, fullCheck: true)
      XCTAssertTrue(rime.getSchemas().contains { $0.schemaId == "wanxiang" })
      rime.shutdown()
    }

    let incoming = exchange.appendingPathComponent(WanxiangSnapshot.filename)
    try original.write(to: incoming)
    let header = try XCTUnwrap(String(data: original, encoding: .utf8))
      .split(separator: "\n").prefix { $0.hasPrefix("#") }.joined(separator: "\n")
    let existingFile = try directory("seed-file").appendingPathComponent(WanxiangSnapshot.filename)
    let existingWord = "云舟手记"
    try Data((header + "\nyún zhōu shǒu jì \t\(existingWord)\tc=12 d=5 t=28\n").utf8).write(to: existingFile)

    let database = WanxiangSnapshot.database
    func transfer(user: URL, file: URL?) throws -> Data {
      let workspace = try directory(UUID().uuidString)
      defer { try? files.removeItem(at: workspace) }
      let live = user.appendingPathComponent(database)
      let staged = workspace.appendingPathComponent(database)
      if files.fileExists(atPath: live.path) { try files.copyItem(at: live, to: staged) }
      let result = try WanxiangDictionary.transfer(
        workspace: workspace, shared: shared, incoming: file, installationID: "myime-test"
      )
      let data = try Data(contentsOf: result)
      if file != nil { try RimeDataAccess.replaceItem(copying: staged, at: live) }
      return data
    }

    func candidates(_ code: String) -> [String] {
      rime.cleanComposition()
      for key in code { _ = rime.inputKey(String(key)) }
      return rime.candidateListWithIndex(index: 0, andCount: 40).map(\.text)
    }

    func checkCandidates(_ user: URL, containsImportedWord: Bool) {
      rime.start(Rime.createTraits(sharedSupportDir: shared.path, userDataDir: user.path))
      defer { rime.shutdown() }
      XCTAssertTrue(rime.setSchema("wanxiang"))
      rime.setSimplifiedChineseMode(key: "traditionalization", value: false)
      XCTAssertTrue(candidates("yunzhoushouji").contains(existingWord))
      XCTAssertEqual(candidates("miaoshufa").contains("喵输法"), containsImportedWord)
    }

    _ = try transfer(user: device, file: existingFile)
    checkCandidates(device, containsImportedWord: false)

    let merged = try transfer(user: device, file: incoming)
    let repeated = try transfer(user: device, file: incoming)
    XCTAssertEqual(try WanxiangSnapshot.validate(merged), 4)
    XCTAssertEqual(repeated, merged)
    checkCandidates(device, containsImportedWord: true)

    let exported = try transfer(user: device, file: nil)
    XCTAssertEqual(exported, merged)
    let exportedFile = try directory("exported").appendingPathComponent(WanxiangSnapshot.filename)
    try exported.write(to: exportedFile)
    _ = try transfer(user: secondDevice, file: exportedFile)
    checkCandidates(secondDevice, containsImportedWord: true)

    // A real transfer temporarily closes a running engine, then restores its session on failure.
    rime.start(Rime.createTraits(sharedSupportDir: shared.path, userDataDir: device.path))
    XCTAssertTrue(rime.setSchema("wanxiang"))
    XCTAssertTrue(candidates("miaoshufa").contains("喵输法"))
    let input = rime.getInputKeys()
    let bad = try directory("bad-input").appendingPathComponent(WanxiangSnapshot.filename)
    try Data("invalid".utf8).write(to: bad)
    let scratch = try directory("failed-merge")
    XCTAssertThrowsError(try WanxiangDictionary.transfer(workspace: scratch, shared: shared, incoming: bad))
    XCTAssertTrue(rime.isRunning())
    XCTAssertEqual(rime.getInputKeys(), input)
    XCTAssertTrue(rime.candidateListWithIndex(index: 0, andCount: 40).contains { $0.text == "喵输法" })
  }
}
