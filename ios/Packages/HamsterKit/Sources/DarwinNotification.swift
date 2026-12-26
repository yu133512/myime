import Combine
import CoreFoundation
import Foundation

public enum DarwinNotification {
  public static func post(_ name: String) {
    let center: CFNotificationCenter? = CFNotificationCenterGetDarwinNotifyCenter()
    guard let center else { return }
    CFNotificationCenterPostNotification(center, CFNotificationName(rawValue: name as CFString), nil, nil, true)
  }

  @MainActor
  public static func observe(
    _ name: String, handler: @escaping @MainActor () -> Void
  ) -> AnyCancellable? {
    let center: CFNotificationCenter? = CFNotificationCenterGetDarwinNotifyCenter()
    guard let center else { return nil }
    let context = Context(handler)
    let observer = Unmanaged.passRetained(context).toOpaque()
    CFNotificationCenterAddObserver(center, observer, { _, observer, _, _, _ in
      guard let observer else { return }
      let context = Unmanaged<Context>.fromOpaque(observer).takeUnretainedValue()
      DispatchQueue.main.async { [weak context] in context?.deliver() }
    }, name as CFString, nil, .deliverImmediately)

    return context.cancellable(name: name)
  }

  private final class Context: @unchecked Sendable {
    private let lock = NSLock()
    private var handler: (@MainActor () -> Void)?

    init(_ handler: @escaping @MainActor () -> Void) {
      self.handler = handler
    }

    func cancellable(name: String) -> AnyCancellable {
      AnyCancellable { self.cancel(name: name) }
    }

    private func cancel(name: String) {
      lock.lock()
      let previous = handler
      handler = nil
      lock.unlock()
      guard let previous else { return }

      // Darwin callbacks run on the main run loop. Keep the registration's
      // retain alive until removal is serialized with those callbacks.
      DispatchQueue.main.async {
        let observer = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterRemoveObserver(
          CFNotificationCenterGetDarwinNotifyCenter(), observer, CFNotificationName(rawValue: name as CFString), nil
        )
        Unmanaged<Context>.fromOpaque(observer).release()
      }
      withExtendedLifetime(previous) {}
    }

    @MainActor
    func deliver() {
      lock.lock()
      let current = handler
      lock.unlock()
      current?()
    }
  }
}
