//
//  SensorAggregate.swift
//  SMCFanKit
//
//  Created by Alexander Goodkind <alex@goodkind.io> on 2026-09-11.
//  Copyright © 2026, all rights reserved.
//

/// Combines temperature readings from several sensors.
public enum SensorAggregate {
  /// The default lower limit excludes readings from inactive CPU cores.
  public static let plausibleFloorC: Float = 10

  /// The upper limit excludes readings of 150 °C or higher.
  public static let plausibleCeilingC: Float = 150

  /// Returns the mean of readings strictly between `floorC` and `plausibleCeilingC`
  /// in degrees Celsius. Returns `nil` when the floor is nonfinite or the input
  /// lacks a reading in that range.
  public static func average(_ readings: [Float], floorC: Float = plausibleFloorC) -> Float? {
    guard floorC.isFinite else { return nil }

    var sum = 0.0
    var count = 0
    for reading in readings where reading > floorC && reading < plausibleCeilingC {
      sum += Double(reading)
      count += 1
    }
    guard count > 0 else { return nil }
    return Float(sum / Double(count))
  }
}
