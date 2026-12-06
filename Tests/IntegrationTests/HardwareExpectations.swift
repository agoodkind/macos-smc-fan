//
//  HardwareExpectations.swift
//  SMCFan
//
//  Created by Alexander Goodkind <alex@goodkind.io> on 2026-04-15.
//  Copyright © 2026, all rights reserved.
//

import Foundation

/// To record expectations for a Mac model:
///
/// 1. Run `sudo smcfan list` to read the fan count and RPM limits.
/// 2. Read `F0md` and `F0Md` with `sudo smcfan read` to find the supported spelling.
/// 3. Run `sudo smcfan read Ftst` to check whether the diagnostic key exists.
/// 4. Run `sudo smcfan set 0 1000`, then `sudo smcfan list` to check the target below the reported minimum.
/// 5. Return fan 0 to automatic control with `sudo smcfan auto 0`.
/// 6. Copy a plist in [Fixtures](Fixtures), use the `hw.model` identifier as its filename,
///    and enter the observations for that model.
struct HardwareExpectations: Codable, Sendable {
  let chipName: String
  let modelIdentifier: String
  let modeKeyFormat: String
  let ftstPresent: Bool
  let fanCount: Int
  let reportedMinRPM: Int
  let reportedMaxRPM: Int
  let belowMinBehavior: BelowMinBehavior
  let autoModeTarget: AutoModeTargetBehavior
  let rpmTolerance: Int
  let manualWakesOtherFans: Bool
  let rampFromIdleSeconds: TimeInterval
}

/// The fixture stores the case name as a string.
enum BelowMinBehavior: Codable, Sendable {
  /// The firmware raises a target below the reported minimum to that minimum.
  case clampedToMin
  /// The firmware keeps the requested target below the reported minimum.
  case preserved

  init(from decoder: any Decoder) throws {
    let wire = try decoder.singleValueContainer().decode(String.self)
    switch wire {
    case "clampedToMin":
      self = .clampedToMin
    case "preserved":
      self = .preserved
    default:
      throw DecodingError.dataCorrupted(
        .init(codingPath: decoder.codingPath, debugDescription: "Unknown BelowMinBehavior: \(wire)")
      )
    }
  }

  func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .clampedToMin:
      try container.encode("clampedToMin")
    case .preserved:
      try container.encode("preserved")
    }
  }
}

enum AutoModeTargetBehavior: Codable, Sendable {
  /// The firmware reports the minimum RPM as the target.
  case minRPM
  /// The firmware reports a target of zero.
  case zero
  /// The target can be zero or the reported minimum RPM.
  case zeroOrMinRPM

  init(from decoder: any Decoder) throws {
    let wire = try decoder.singleValueContainer().decode(String.self)
    switch wire {
    case "minRPM":
      self = .minRPM
    case "zero":
      self = .zero
    case "zeroOrMinRPM":
      self = .zeroOrMinRPM
    default:
      throw DecodingError.dataCorrupted(
        .init(
          codingPath: decoder.codingPath,
          debugDescription: "Unknown AutoModeTargetBehavior: \(wire)"
        )
      )
    }
  }

  func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .minRPM:
      try container.encode("minRPM")
    case .zero:
      try container.encode("zero")
    case .zeroOrMinRPM:
      try container.encode("zeroOrMinRPM")
    }
  }
}

extension HardwareExpectations {

  /// Return nil if the model lacks a fixture or the test cannot read or decode it.
  static func detect() -> HardwareExpectations? {
    let model = currentModel
    let fixturesDir = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .appendingPathComponent("Fixtures")
    let plistURL = fixturesDir.appendingPathComponent("\(model).plist")

    guard FileManager.default.fileExists(atPath: plistURL.path) else {
      return nil
    }

    do {
      let data = try Data(contentsOf: plistURL)
      return try PropertyListDecoder().decode(HardwareExpectations.self, from: data)
    } catch {
      fputs(
        "[HardwareExpectations] Failed to decode \(plistURL.lastPathComponent): \(error)\n", stderr)
      return nil
    }
  }

  static var currentModel: String {
    var size = 0
    sysctlbyname("hw.model", nil, &size, nil, 0)
    var model = [CChar](repeating: 0, count: size)
    sysctlbyname("hw.model", &model, &size, nil, 0)
    return String(
      bytes: model.prefix { $0 != 0 }.map { UInt8($0) },
      encoding: .utf8
    ) ?? ""
  }
}
