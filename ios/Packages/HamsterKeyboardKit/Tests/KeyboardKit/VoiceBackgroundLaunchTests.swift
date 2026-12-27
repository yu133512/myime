import HamsterKit
import UIKit
import XCTest
@testable import HamsterKeyboardKit

final class VoiceBackgroundLaunchTests: XCTestCase {
  /// Stands in for FrontBoard, which returns first and calls the kept block later.
  private final class LateService: NSObject {
    var modernReply: ((AnyObject?, NSError?) -> Void)?
    var legacyReply: ((NSError?) -> Void)?
    var bundleID: NSString?
    var port: UInt32 = 0

    @objc(openApplication:withOptions:completion:)
    func open(_ id: NSString, options: NSObject, completion: @escaping (AnyObject?, NSError?) -> Void) {
      bundleID = id
      modernReply = completion
    }

    @objc(openApplication:options:clientPort:withResult:)
    func open(_ id: NSString, options: NSDictionary, port: UInt32, result: @escaping (NSError?) -> Void) {
      bundleID = id
      self.port = port
      legacyReply = result
    }
  }

  @MainActor
  func testKeptModernReplyDoesNotCrashAndReportsFailure() async {
    let service = LateService()
    let failed = expectation(description: "failure")
    XCTAssertTrue(VoiceBackgroundLaunch.sendModern(to: service, settings: NSObject()) { failure in
      XCTAssertEqual(failure.step, "frontboard.open")
      XCTAssertEqual(failure.code, 7)
      failed.fulfill()
    })
    XCTAssertEqual(service.bundleID, "app.myime.ios")
    let reply = service.modernReply
    DispatchQueue.global().async { reply?(nil, NSError(domain: "test", code: 7)) }
    await fulfillment(of: [failed], timeout: 5)
  }

  @MainActor
  func testKeptLegacyReplyDoesNotCrashAndReportsFailure() async {
    let service = LateService()
    let failed = expectation(description: "failure")
    XCTAssertTrue(VoiceBackgroundLaunch.sendLegacy(to: service, options: [:], port: 42) { failure in
      XCTAssertEqual(failure.step, "frontboard.systemOpen")
      XCTAssertEqual(failure.code, 8)
      failed.fulfill()
    })
    XCTAssertEqual(service.port, 42)
    let reply = service.legacyReply
    DispatchQueue.global().async { reply?(NSError(domain: "test", code: 8)) }
    await fulfillment(of: [failed], timeout: 5)
  }

  @MainActor
  private final class Received {
    var failure: VoiceSessionStore.Failure?
  }

  /// Runs the system framework itself. The app is not installed in the test
  /// simulator, so only the keyboard surviving the request is checked.
  @MainActor
  func testRealFrontBoardRequestDoesNotCrash() async throws {
    let received = Received()
    VoiceBackgroundLaunch.request { received.failure = $0 }
    try await Task.sleep(nanoseconds: 3_000_000_000)
    let failure = received.failure
    print("FrontBoard reply:", failure.map { "\($0.step) \($0.code)" } ?? "none")
    XCTAssertNotEqual(failure?.step, "frontboard.load")
    XCTAssertNotEqual(failure?.step, "frontboard.selector")
  }

  private final class NoDocumentProxy: NSObject {
    @objc var documentIdentifier: NSUUID? { nil }
  }

  func testMissingDocumentIdentifierDoesNotCrash() {
    let proxy = unsafeBitCast(NoDocumentProxy() as NSObject, to: UITextDocumentProxy.self)
    XCTAssertNil(proxy.currentDocument)
    XCTAssertEqual(proxy.stableDocument, proxy.stableDocument)
    let known = PreviewTextDocumentProxy()
    XCTAssertEqual(known.stableDocument, known.documentIdentifier)
  }
}
