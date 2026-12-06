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

/// Use runtime detection or supply explicit values for a hardware-specific SMC key configuration.
public struct SMCHardwareConfig {
  /// Hardware can expose `F%dmd` or `F%dMd` as its fan mode key format.
  public let modeKeyFormat: String

  /// This flag indicates whether hardware exposes `Ftst` (force test).
  public let ftstAvailable: Bool

  /// Initialize with explicit values.
  public init(modeKeyFormat: String, ftstAvailable: Bool) {
    self.modeKeyFormat = modeKeyFormat
    self.ftstAvailable = ftstAvailable
  }

  // MARK: - Hardware Detection

  /// Probe fan 0 for its mode key spelling and check whether `Ftst` returns data.
  /// If neither spelling returns data, `modeKeyFormat` defaults to lowercase.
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
