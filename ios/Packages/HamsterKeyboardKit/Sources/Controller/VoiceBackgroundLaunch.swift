import Darwin
import Foundation
import HamsterKit
import ObjectiveC

/// The only private API used by the voice keyboard. Never requests foreground activation.
@MainActor
enum VoiceBackgroundLaunch {
  private static let framework = dlopen(
    "/System/Library/PrivateFrameworks/FrontBoardServices.framework/FrontBoardServices",
    RTLD_LAZY | RTLD_LOCAL
  )
  private static let bundleID = "app.myime.ios" as NSString
  private static let modernSelector = NSSelectorFromString("openApplication:withOptions:completion:")
  private static let legacySelector = NSSelectorFromString("openApplication:options:clientPort:withResult:")

  static func request(_ completion: @escaping @MainActor @Sendable (VoiceSessionStore.Failure) -> Void) {
    guard framework != nil else {
      completion(.init("frontboard.load", -1, "后台启动服务不可用。"))
      return
    }
    // Runtime value of FBSOpenApplicationOptionKeyActivateSuspended.
    let options = ["__ActivateSuspended": true] as NSDictionary
    if openModern(options, completion) || openLegacy(options, completion) { return }
    completion(.init("frontboard.selector", -2, "系统没有可用的后台启动接口。"))
  }

  private static func openModern(
    _ options: NSDictionary, _ failure: @escaping @MainActor @Sendable (VoiceSessionStore.Failure) -> Void
  ) -> Bool {
    guard let service = classObject("FBSOpenApplicationService", "serviceWithDefaultShellEndpoint"),
          let type = NSClassFromString("FBSOpenApplicationOptions"),
          let factory = class_getClassMethod(type, NSSelectorFromString("optionsWithDictionary:")),
          service.responds(to: modernSelector) else { return false }
    typealias OptionsFactory = @convention(c) (AnyClass, Selector, NSDictionary) -> Unmanaged<NSObject>?
    let makeOptions = unsafeBitCast(method_getImplementation(factory), to: OptionsFactory.self)
    guard let settings = makeOptions(type, NSSelectorFromString("optionsWithDictionary:"), options)?
      .takeUnretainedValue() else { return false }
    return sendModern(to: service, settings: settings, failure)
  }

  /// FrontBoard keeps the reply block and calls it later. Without `@escaping`,
  /// Swift aborts the keyboard process as soon as the request returns.
  static func sendModern(
    to service: NSObject, settings: NSObject,
    _ failure: @escaping @MainActor @Sendable (VoiceSessionStore.Failure) -> Void
  ) -> Bool {
    guard let method = service.method(for: modernSelector) else { return false }
    typealias Reply = @convention(block) @Sendable (AnyObject?, NSError?) -> Void
    typealias Open = @convention(c) (NSObject, Selector, NSString, NSObject, @escaping Reply) -> Void
    let call = unsafeBitCast(method, to: Open.self)
    call(service, modernSelector, bundleID, settings) { _, error in
      guard let error else { return }
      let code = error.code
      DispatchQueue.main.async { failure(.init("frontboard.open", code, "后台启动请求失败。")) }
    }
    return true
  }

  private static func openLegacy(
    _ options: NSDictionary, _ failure: @escaping @MainActor @Sendable (VoiceSessionStore.Failure) -> Void
  ) -> Bool {
    let portSelector = NSSelectorFromString("createClientPort")
    guard let service = classObject("FBSSystemService", "sharedService"),
          service.responds(to: legacySelector),
          service.responds(to: portSelector), let createPort = service.method(for: portSelector) else { return false }
    typealias CreatePort = @convention(c) (NSObject, Selector) -> mach_port_t
    let port = unsafeBitCast(createPort, to: CreatePort.self)(service, portSelector)
    guard port != 0 else { return false }
    return sendLegacy(to: service, options: options, port: port, failure)
  }

  static func sendLegacy(
    to service: NSObject, options: NSDictionary, port: mach_port_t,
    _ failure: @escaping @MainActor @Sendable (VoiceSessionStore.Failure) -> Void
  ) -> Bool {
    guard let open = service.method(for: legacySelector) else { return false }
    typealias Reply = @convention(block) @Sendable (NSError?) -> Void
    typealias Open = @convention(c) (NSObject, Selector, NSString, NSDictionary, mach_port_t, @escaping Reply) -> Void
    unsafeBitCast(open, to: Open.self)(service, legacySelector, bundleID, options, port) { error in
      guard let error else { return }
      let code = error.code
      DispatchQueue.main.async { failure(.init("frontboard.systemOpen", code, "后台启动请求失败。")) }
    }
    return true
  }

  private static func classObject(_ name: String, _ factory: String) -> NSObject? {
    let selector = NSSelectorFromString(factory)
    guard let type = NSClassFromString(name), let method = class_getClassMethod(type, selector) else { return nil }
    typealias Factory = @convention(c) (AnyClass, Selector) -> Unmanaged<NSObject>?
    return unsafeBitCast(method_getImplementation(method), to: Factory.self)(type, selector)?.takeUnretainedValue()
  }
}
