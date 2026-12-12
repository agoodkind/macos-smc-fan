//
//  TemperatureSmoother.swift
//  SMCFanKit
//
//  Created by Alexander Goodkind <alex@goodkind.io> on 2026-09-11.
//  Copyright © 2026, all rights reserved.
//

import Foundation

/// Smooths readings from one sensor with an exponential moving average.
/// Callers must serialize access to each instance.
public final class TemperatureSmoother {
  private let tau: TimeInterval
  private var lastSample: (temperature: Float, time: TimeInterval)?

  /// Sets the time constant in seconds. A nonpositive or nonfinite value disables smoothing.
  public init(tau: TimeInterval) {
    self.tau = tau.isFinite ? max(0, tau) : 0
  }

  /// Returns the first valid reading unchanged. Each later reading contributes
  /// a fraction of the difference from the last result. The fraction equals
  /// the elapsed time divided by `tau`, up to a maximum of one.
  ///
  /// Supply a monotonic timestamp in seconds. A missing or nonfinite reading,
  /// a nonfinite timestamp, or a timestamp that does not advance leaves the
  /// previous result and timestamp unchanged. The result remains `nil` until
  /// the first valid sample.
  @discardableResult
  public func update(
    _ raw: Float?, now: TimeInterval = ProcessInfo.processInfo.systemUptime
  ) -> Float? {
    guard let raw, raw.isFinite, now.isFinite else { return lastSample?.temperature }

    var temperature = raw
    if let previous = lastSample {
      let elapsed = now - previous.time
      guard elapsed > 0 else { return previous.temperature }

      if elapsed < tau {
        let weight = elapsed / tau
        let delta = Double(raw) - Double(previous.temperature)
        temperature = Float(Double(previous.temperature) + weight * delta)
      }
    }

    lastSample = (temperature, now)
    return temperature
  }

  /// Discards the previous temperature and timestamp when the sensor or mode changes.
  public func reset() {
    lastSample = nil
  }
}
