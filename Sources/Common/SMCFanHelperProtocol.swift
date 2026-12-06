//
//  SMCFanHelperProtocol.swift
//  SMCFan
//
//  Created by Alexander Goodkind <alex@goodkind.io> on 2026-01-18.
//  Copyright © 2026, all rights reserved.
//

import Foundation

// MARK: - Types

/// Reports a fan's measured speed, target, limits, and mode.
public struct FanInfo: Sendable {
  public let actualRPM: Float
  public let targetRPM: Float
  public let minRPM: Float
  public let maxRPM: Float
  public let manualMode: Bool

  public init(
    actualRPM: Float,
    targetRPM: Float,
    minRPM: Float,
    maxRPM: Float,
    manualMode: Bool
  ) {
    self.actualRPM = actualRPM
    self.targetRPM = targetRPM
    self.minRPM = minRPM
    self.maxRPM = maxRPM
    self.manualMode = manualMode
  }
}

// MARK: - SMCFanHelperProtocolVersion

public enum SMCFanHelperProtocolVersion {
  public static let identity: UInt = 1
}

// MARK: - SMCFanHelperIdentity

public struct SMCFanHelperIdentity: Codable, Equatable, Sendable {
  public let version: String
  public let build: String
  public let commit: String
  public let executableHash: String
  public let protocolVersion: UInt

  public init(
    version: String,
    build: String,
    commit: String,
    executableHash: String,
    protocolVersion: UInt
  ) {
    self.version = version
    self.build = build
    self.commit = commit
    self.executableHash = executableHash
    self.protocolVersion = protocolVersion
  }
}

// MARK: - SMCFanHelperIdentityReply

public typealias SMCFanHelperIdentityReply =
  @Sendable (
    Bool,
    String,
    String,
    String,
    String,
    UInt,
    String?
  ) -> Void

/// Clients can request any integer priority. A higher priority can preempt a fan's current owner.
public enum SMCFanPriority {
  /// Use for normal fan curve adjustments.
  public static let curveNormal = 10
  /// Use while cooling down after unloading a language model.
  public static let llmCooling = 20
  /// Use while a language model runs inference.
  public static let llmActive = 50
  /// Use when a user requests a fan boost.
  public static let userBoost = 50
}

// MARK: - SMCFanHelperIdentityProtocol

@objc public protocol SMCFanHelperIdentityProtocol {
  func smcGetIdentity(reply: @escaping SMCFanHelperIdentityReply)
}

// MARK: - SMCFanHelperProtocol

/// Write replies include a `preempted` flag to distinguish a priority conflict from an SMC failure.
@objc public protocol SMCFanHelperProtocol: SMCFanHelperIdentityProtocol {
  /// Open an SMC connection for helper requests.
  func smcOpen(reply: @escaping @Sendable (Bool, String?) -> Void)

  /// Release an open helper connection to SMC.
  func smcClose(reply: @escaping @Sendable (Bool, String?) -> Void)

  /// Read a single SMC key.
  func smcReadKey(
    _ key: String,
    reply: @escaping @Sendable (Bool, Float, String?) -> Void
  )

  /// Return success flags, values, and error messages in `keys` order.
  /// A failed read returns zero for its value. A successful read returns an empty error string.
  func smcReadKeys(
    _ keys: [String],
    reply: @escaping @Sendable ([Bool], [Float], [String]) -> Void
  )

  /// Write a value to an SMC key.
  func smcWriteKey(
    _ key: String,
    value: Float,
    reply: @escaping @Sendable (Bool, String?) -> Void
  )

  /// Read how many fans this system has.
  func smcGetFanCount(
    reply: @escaping @Sendable (Bool, UInt, String?) -> Void
  )

  /// Each reply contains success, actual RPM, target RPM, minimum RPM, maximum RPM,
  /// manual mode, and an optional error, in that order.
  func smcGetFanInfo(
    _ fanIndex: UInt,
    reply:
      @escaping @Sendable (
        Bool,
        Float,
        Float,
        Float,
        Float,
        Bool,
        String?
      ) -> Void
  )

  /// Request a target speed for one fan. A reply contains `preempted=true` if a
  /// higher priority client owns that fan. A claim expires when its owner stops writing
  /// for a full ownership timeout.
  func smcSetFanRPM(
    _ fanIndex: UInt,
    rpm: Float,
    priority: Int,
    reply: @escaping @Sendable (Bool, Bool, String?) -> Void
  )

  /// Restore automatic control for this fan using `smcSetFanRPM` priority rules.
  func smcSetFanAuto(
    _ fanIndex: UInt,
    priority: Int,
    reply: @escaping @Sendable (Bool, Bool, String?) -> Void
  )

  /// List available SMC keys.
  func smcEnumerateKeys(
    reply: @escaping @Sendable ([String]) -> Void
  )

  /// Give this connection a name for ownership reports. Reports show `<unregistered>`
  /// until a client registers its name.
  func smcRegisterClient(
    name: String,
    reply: @escaping @Sendable (Bool, String?) -> Void
  )

  /// Return fan indices, client names, priorities, and claim ages in matching order.
  func smcGetOwnership(
    reply: @escaping @Sendable ([UInt], [String], [Int], [Double]) -> Void
  )
}

/// A client can implement this protocol to receive daemon log messages.
@objc public protocol SMCFanClientProtocol {
  func logMessage(_ message: String)
}
