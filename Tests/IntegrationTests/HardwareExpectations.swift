//
//  HardwareExpectations.swift
//  SMCFan
//
//  Created by Alexander Goodkind <alex@goodkind.io> on 2026-04-15.
//  Copyright © 2026, all rights reserved.
//

import Foundation

/// Integration tests load a plist for each supported Mac model. To add a model:
///
/// 1. Run `sudo smcfan list` to read fan counts and RPM limits.
/// 2. Run `sudo smcfan read F0md` and `sudo smcfan read F0Md` to check which spelling works.
/// 3. Run `sudo smcfan read Ftst` to check whether this diagnostic key exists.
/// 4. Run `sudo smcfan set 0 1000`, then `sudo smcfan list` to see how firmware handles a target below its reported minimum.
/// 5. Return fan 0 to automatic control with `sudo smcfan auto 0`.
/// 6. Copy a plist in [Fixtures](Fixtures) and name it after this Mac's `hw.model`, such as `Mac18,3.plist`.
/// 7. Enter this model's readings and submit its fixture in a pull request.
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

/// Fixtures store camelCase strings. Explicit `Codable` methods preserve those spellings
/// without requiring a `String` raw type or a lint exception for case names.
enum BelowMinBehavior: Codable, Sendable {
  /// Firmware raises a low target to its reported minimum, for example `Target: 2317`.
  case clampedToMin
  /// Firmware preserves a requested target below its reported minimum, for example `Target: 1000`.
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

/// This enum uses explicit `Codable` methods for fixture strings, as `BelowMinBehavior` does.
enum AutoModeTargetBehavior: Codable, Sendable {
  /// Expect `thermalmonitord` to use this fan's minimum RPM as its automatic target.
  case minRPM
  /// Expect a target of zero under system control.
  case zero
  /// Accept zero or minimum RPM because automatic targets can vary with thermal state.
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

  /// Return nil if this model lacks a fixture or setup cannot read or decode its contents.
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
