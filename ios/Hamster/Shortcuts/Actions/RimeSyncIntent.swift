//
//  RimeSyncIntent.swift
//  Hamster
//
//  Created by morse on 22/6/2023.
//

import AppIntents
import HamsteriOS
import HamsterKit
import OSLog

@available(iOS 16.0, *)
struct RimeSyncIntent: AppIntent {
  static var title: LocalizedStringResource = "RIME 同步"

  static var description = IntentDescription("MyIME - RIME 同步")

  static var openAppWhenRun: Bool {
    return false
  }

  static var authenticationPolicy: IntentAuthenticationPolicy {
    .alwaysAllowed
  }

  func perform() async throws -> some ReturnsValue & ProvidesDialog {
    do {
      let hamsterConfiguration = HamsterAppDependencyContainer.shared.configuration
      try HamsterAppDependencyContainer.shared.rimeContext.syncRime(configuration: hamsterConfiguration)
      return .result(dialog: .init("RIME 同步完成"))
    } catch {
      Logger.statistics.error("RimeSyncIntent failed: \(error)")
      return .result(dialog: .init("RIME 同步失败"))
    }
  }
}
