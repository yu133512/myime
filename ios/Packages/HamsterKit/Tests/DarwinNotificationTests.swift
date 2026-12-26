import Combine
import Foundation
import XCTest
@testable import HamsterKit

final class DarwinNotificationTests: XCTestCase {
  @MainActor
  func testDeliveryAndRepeatedCancellation() throws {
    let name = "app.myime.test.darwin." + UUID().uuidString
    let firstDelivery = expectation(description: "Delivered on main")
    let cancelledDelivery = expectation(description: "Cancelled observer stayed silent")
    cancelledDelivery.isInverted = true
    var receivedFirst = false
    let observation = try XCTUnwrap(DarwinNotification.observe(name) {
      XCTAssertTrue(Thread.isMainThread)
      if receivedFirst {
        cancelledDelivery.fulfill()
      } else {
        receivedFirst = true
        firstDelivery.fulfill()
      }
    })

    DarwinNotification.post(name)
    wait(for: [firstDelivery], timeout: 2)
    observation.cancel()
    observation.cancel()

    let secondDelivery = expectation(description: "Second post reached an active observer")
    let active = try XCTUnwrap(DarwinNotification.observe(name) { secondDelivery.fulfill() })
    defer { active.cancel() }
    DarwinNotification.post(name)
    wait(for: [secondDelivery, cancelledDelivery], timeout: 1)
  }

  @MainActor
  func testReleasingObservationCancelsIt() throws {
    let name = "app.myime.test.darwin." + UUID().uuidString
    let releasedDelivery = expectation(description: "Released observer stayed silent")
    releasedDelivery.isInverted = true
    var observation: AnyCancellable? = DarwinNotification.observe(name) { releasedDelivery.fulfill() }
    XCTAssertNotNil(observation)
    observation = nil

    let delivery = expectation(description: "Post reached an active observer")
    let active = try XCTUnwrap(DarwinNotification.observe(name) { delivery.fulfill() })
    defer { active.cancel() }
    DarwinNotification.post(name)
    wait(for: [delivery, releasedDelivery], timeout: 1)
  }
}
