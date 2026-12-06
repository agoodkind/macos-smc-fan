//
//  FanController.swift
//  SMCFanKit
//
//  Created by Alexander Goodkind <alex@goodkind.io> on 2026-04-14.
//  Copyright © 2026, all rights reserved.
//

import AppLog
import Foundation
import SMCKit

private let log = AppLog.make(category: "FanControl")

/// The controller allows firmware time to process `Ftst` before the first manual mode write.
private let ftstSettleDelaySeconds: TimeInterval = 0.5
private let ftstSettleDelayNanoseconds: UInt64 = 500_000_000
/// The controller waits between attempts to write the fan mode key.
private let ftstRetryDelaySeconds: TimeInterval = 0.1
private let ftstRetryDelayNanoseconds: UInt64 = 100_000_000

// MARK: - Fan Control Strategy

/// The strategy identifies the write sequence that enabled manual fan control.
public enum FanControlStrategy: Sendable {
  /// The SMC accepted the first write to the fan mode key.
  case direct

  /// The controller set the force test flag (`Ftst`) before retrying the fan mode write.
  case ftstUnlock
}

// MARK: - Fan Controller

/// Use the controller to enable manual fan control and reset the force test flag.
public class FanController {
  public let connection: SMCConnection
  public let config: SMCHardwareConfig

  public init(connection: SMCConnection) {
    self.connection = connection
    self.config = SMCHardwareConfig.detectHardwareKeys(connection: connection)
  }

  public init(connection: SMCConnection, hardwareConfig: SMCHardwareConfig) {
    self.connection = connection
    self.config = hardwareConfig
  }

  // MARK: - Control Operations

  /// Try a direct mode write first. If the write fails and the force test flag exists, use the flag to unlock the fan.
  public func enableManualMode(fanIndex: Int) throws -> FanControlStrategy {
    let modeKey = SMCFanKey.key(config.modeKeyFormat, fan: fanIndex)

    do {
      try connection.writeKey(modeKey, bytes: [1])
      log.debug(
        "fan.manual.enabled fan=\(fanIndex, privacy: .public) modeKey=\(modeKey, privacy: .public) strategy=direct"
      )
      return .direct
    } catch {
      log.debug(
        "fan.manual.direct.failed fan=\(fanIndex, privacy: .public) modeKey=\(modeKey, privacy: .public) ftstAvailable=\(config.ftstAvailable, privacy: .public)"
      )
      guard config.ftstAvailable else {
        log.error("fan.manual.failed fan=\(fanIndex, privacy: .public) reason=no-ftst")
        throw SMCError.firmware(.notFound)
      }
    }

    log.debug("fan.manual.ftst.start fan=\(fanIndex, privacy: .public)")
    try unlockFanControlSync(fanIndex: fanIndex)
    log.debug("fan.manual.enabled fan=\(fanIndex, privacy: .public) strategy=ftstUnlock")
    return .ftstUnlock
  }

  /// Set `Ftst` and retry the manual mode write. The calling thread waits between attempts.
  public func unlockFanControlSync(
    fanIndex: Int = 0,
    maxRetries: Int = 100,
    timeout: TimeInterval = 10.0
  ) throws {
    log.debug("fan.ftst.write fan=\(fanIndex, privacy: .public) value=1")
    try connection.writeKey(SMCFanKey.forceTest, bytes: [1])

    Thread.sleep(forTimeInterval: ftstSettleDelaySeconds)

    let modeKey = SMCFanKey.key(config.modeKeyFormat, fan: fanIndex)
    let start = Date()
    let deadline = start.addingTimeInterval(timeout)

    var attempt = 0
    for _ in 0..<maxRetries {
      attempt += 1
      do {
        try connection.writeKey(modeKey, bytes: [1])
        let elapsed = Date().timeIntervalSince(start)
        log.debug(
          "fan.ftst.unlocked fan=\(fanIndex, privacy: .public) attempts=\(attempt, privacy: .public) elapsed=\(String(format: "%.2f", elapsed), privacy: .public)s"
        )
        return
      } catch {
        if Date() >= deadline {
          let elapsed = Date().timeIntervalSince(start)
          log.error(
            "fan.ftst.timeout fan=\(fanIndex, privacy: .public) attempts=\(attempt, privacy: .public) elapsed=\(String(format: "%.2f", elapsed), privacy: .public)s"
          )
          throw SMCError.timeout
        }
        Thread.sleep(forTimeInterval: ftstRetryDelaySeconds)
      }
    }

    let elapsed = Date().timeIntervalSince(start)
    log.error(
      "fan.ftst.exhausted fan=\(fanIndex, privacy: .public) maxRetries=\(maxRetries, privacy: .public) elapsed=\(String(format: "%.2f", elapsed), privacy: .public)s"
    )
    throw SMCError.timeout
  }

  /// Set `Ftst` and retry the manual mode write. The task suspends between attempts.
  public func unlockFanControl(
    fanIndex: Int = 0,
    maxRetries: Int = 100,
    timeout: TimeInterval = 10.0
  ) async throws {
    log.debug("fan.ftst.write fan=\(fanIndex, privacy: .public) value=1")
    try connection.writeKey(SMCFanKey.forceTest, bytes: [1])

    try await Task.sleep(nanoseconds: ftstSettleDelayNanoseconds)

    let modeKey = SMCFanKey.key(config.modeKeyFormat, fan: fanIndex)
    let start = Date()
    let deadline = start.addingTimeInterval(timeout)

    var attempt = 0
    for _ in 0..<maxRetries {
      attempt += 1
      do {
        try connection.writeKey(modeKey, bytes: [1])
        let elapsed = Date().timeIntervalSince(start)
        log.debug(
          "fan.ftst.unlocked fan=\(fanIndex, privacy: .public) attempts=\(attempt, privacy: .public) elapsed=\(String(format: "%.2f", elapsed), privacy: .public)s"
        )
        return
      } catch {
        if Date() >= deadline {
          let elapsed = Date().timeIntervalSince(start)
          log.error(
            "fan.ftst.timeout fan=\(fanIndex, privacy: .public) attempts=\(attempt, privacy: .public) elapsed=\(String(format: "%.2f", elapsed), privacy: .public)s"
          )
          throw SMCError.timeout
        }
        try await Task.sleep(nanoseconds: ftstRetryDelayNanoseconds)
      }
    }

    let elapsed = Date().timeIntervalSince(start)
    log.error(
      "fan.ftst.exhausted fan=\(fanIndex, privacy: .public) maxRetries=\(maxRetries, privacy: .public) elapsed=\(String(format: "%.2f", elapsed), privacy: .public)s"
    )
    throw SMCError.timeout
  }

  /// Clear the force test flag.
  public func resetFanControl() throws {
    log.debug("fan.ftst.reset value=0")
    try connection.writeKey(SMCFanKey.forceTest, bytes: [0])
    log.notice("fan.control.reset.done")
  }
}
