//
//  SMCHardwareConfig.swift
//  SMCFanKit
//
//  Created by Alexander Goodkind <alex@goodkind.io> on 2026-04-14.
//  Copyright © 2026, all rights reserved.
//

import AppLog
import Foundation
import SMCKit

private let log = AppLog.make(category: "FanControl")

// MARK: - Hardware Configuration

/// This configuration records the fan mode key format and availability of the `Ftst` force test key.
public struct SMCHardwareConfig {
  public let modeKeyFormat: String

  public let ftstAvailable: Bool

  public init(modeKeyFormat: String, ftstAvailable: Bool) {
    self.modeKeyFormat = modeKeyFormat
    self.ftstAvailable = ftstAvailable
  }

  // MARK: - Hardware Detection

  /// Probe fan 0 for the mode key spelling and check whether the SMC can read `Ftst`.
  /// If neither spelling returns data, the configuration defaults to the lowercase spelling.
  public static func detectHardwareKeys(connection: SMCConnection) -> SMCHardwareConfig {
    var modeKey = SMCFanKey.modeLower
    for candidate in [SMCFanKey.modeLower, SMCFanKey.modeUpper] {
      let testKey = SMCFanKey.key(candidate, fan: 0)
      if let (_, size) = try? connection.readKey(testKey), size > 0 {
        log.debug(
          "hw.probe.modeKey key=\(testKey, privacy: .public) found=true size=\(size, privacy: .public) format=\(candidate, privacy: .public)"
        )
        modeKey = candidate
        break
      }
      log.debug("hw.probe.modeKey key=\(testKey, privacy: .public) found=false")
    }

    var ftst = false
    if let (_, size) = try? connection.readKey(SMCFanKey.forceTest), size > 0 {
      log.debug("hw.probe.ftst found=true size=\(size, privacy: .public)")
      ftst = true
    } else {
      log.debug("hw.probe.ftst found=false")
    }

    log.debug(
      "hw.detected modeKeyFormat=\(modeKey, privacy: .public) ftstAvailable=\(ftst, privacy: .public)"
    )
    return SMCHardwareConfig(modeKeyFormat: modeKey, ftstAvailable: ftst)
  }
}
