import XCTest
@testable import HamsterKit

final class VoiceTransferStoreTests: XCTestCase {
  private var root: URL {
    FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
  }

  func testRoundTripAndBackupExclusion() throws {
    let directory = root
    defer { try? FileManager.default.removeItem(at: directory) }
    let writer = VoiceTransferStore(directory: directory)
    let reader = VoiceTransferStore(directory: directory)
    let id = try writer.begin()
    let resource = try directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
    XCTAssertEqual(resource.isExcludedFromBackup, true)
    XCTAssertEqual(try reader.pendingRequest(), id)
    XCTAssertTrue(try writer.publish("语音输入", for: id))
    XCTAssertEqual(try reader.takeResult(), "语音输入")
    XCTAssertNil(try writer.takeResult())
    XCTAssertNil(try reader.pendingRequest())
  }

  func testExpiredRequestAndResultAreRemoved() throws {
    let directory = root
    defer { try? FileManager.default.removeItem(at: directory) }
    var date = Date()
    let store = VoiceTransferStore(directory: directory, now: { date })
    let id = try store.begin()
    date.addTimeInterval(120)
    XCTAssertFalse(try store.publish("过期请求", for: id))
    XCTAssertNil(try store.pendingRequest())

    let next = try store.begin()
    date.addTimeInterval(119)
    XCTAssertTrue(try store.publish("有效请求", for: next))
    date.addTimeInterval(2)
    XCTAssertNil(try store.pendingRequest())
    date.addTimeInterval(118)
    XCTAssertNil(try store.takeResult())
    XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
  }

  func testLinksUseTheMicrophoneOnlyForAKeyboardRequest() throws {
    let directory = root
    defer { try? FileManager.default.removeItem(at: directory) }
    var date = Date()
    let store = VoiceTransferStore(directory: directory, now: { date })
    let ignored = VoiceTransferStore.Opening(request: nil, standby: false)
    XCTAssertFalse(ignored.record)
    for standby in [false, true] {
      XCTAssertEqual(store.opening(fromLink: true, standby: standby), ignored)
      XCTAssertEqual(VoiceTransferStore(directory: nil).opening(fromLink: true, standby: standby), ignored)
    }

    let id = try store.begin()
    XCTAssertEqual(store.opening(fromLink: false, standby: false), ignored)
    let opening = store.opening(fromLink: true, standby: true)
    XCTAssertEqual(opening, .init(request: id, standby: true))
    XCTAssertTrue(opening.record)
    XCTAssertFalse(store.opening(fromLink: true, standby: false).standby)

    try store.cancel(id)
    XCTAssertEqual(store.opening(fromLink: true, standby: true), ignored)
    try store.begin()
    date.addTimeInterval(120)
    XCTAssertEqual(store.opening(fromLink: true, standby: true), ignored)
  }

  func testStaleWriterAndCancelCannotChangeNewRequest() throws {
    let directory = root
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = VoiceTransferStore(directory: directory)
    let old = try store.begin()
    let current = try store.begin()
    try store.cancel(old)
    XCTAssertFalse(try store.publish("旧结果", for: old))
    XCTAssertFalse(try store.publish(" ", for: current))
    XCTAssertEqual(try store.pendingRequest(), current)
    try store.cancel(current)
    XCTAssertNil(try store.pendingRequest())
  }

  func testMismatchingResultIDIsDiscarded() throws {
    let directory = root
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = VoiceTransferStore(directory: directory)
    let id = try store.begin()
    XCTAssertTrue(try store.publish("结果", for: id))
    let file = directory.appendingPathComponent("transfer.json")
    var transfer = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    var result = try XCTUnwrap(transfer["result"] as? [String: Any])
    result["id"] = UUID().uuidString
    transfer["result"] = result
    try JSONSerialization.data(withJSONObject: transfer).write(to: file)
    XCTAssertNil(try store.takeResult())
    XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
  }

  func testTwoInstancesCompeteForOneResult() throws {
    let directory = root
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = VoiceTransferStore(directory: directory)
    let id = try store.begin()
    XCTAssertTrue(try store.publish("只能取一次", for: id))
    let results = Outcomes()
    DispatchQueue.concurrentPerform(iterations: 2) { _ in
      results.add(Result { try VoiceTransferStore(directory: directory).takeResult() })
    }
    XCTAssertEqual(try results.values.map { try $0.get() }.compactMap { $0 }, ["只能取一次"])
  }

  private final class Outcomes: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var values: [Result<String?, Error>] = []

    func add(_ value: Result<String?, Error>) {
      lock.lock()
      values.append(value)
      lock.unlock()
    }
  }
}
