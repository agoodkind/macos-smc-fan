//
//  TemperatureSmootherTests.swift
//  SMCFanKitTests
//
//  Created by Alexander Goodkind <alex@goodkind.io> on 2026-09-11.
//  Copyright © 2026, all rights reserved.
//

import Foundation
import SMCFanKit
import Testing

@Suite("TemperatureSmoother")
struct TemperatureSmootherTests {
  @Test("The first reading sets the initial value")
  func firstSample() {
    let smoother = TemperatureSmoother(tau: 20)
    #expect(smoother.update(nil, now: 0) == nil)
    #expect(smoother.update(50, now: 0) == 50)
  }

  @Test("Each interval determines the weight of the new reading")
  func elapsedTime() {
    let smoother = TemperatureSmoother(tau: 20)
    smoother.update(50, now: 0)
    #expect(smoother.update(60, now: 2) == 51)
    #expect(smoother.update(41, now: 12) == 46)
    #expect(smoother.update(70, now: 32) == 70)
    #expect(smoother.update(40, now: 62) == 40)
  }

  @Test(
    "A nonpositive or nonfinite time constant disables smoothing",
    arguments: [0, -1, TimeInterval.nan, .infinity, -.infinity])
  func disabledSmoothing(tau: TimeInterval) {
    let smoother = TemperatureSmoother(tau: tau)
    smoother.update(50, now: 0)
    #expect(smoother.update(90, now: 2) == 90)
  }

  @Test(
    "Missing and nonfinite readings leave the last accepted sample intact",
    arguments: [nil, Float.nan, .infinity, -.infinity])
  func invalidReading(reading: Float?) {
    let smoother = TemperatureSmoother(tau: 20)
    #expect(smoother.update(reading, now: 0) == nil)
    smoother.update(50, now: 1)
    #expect(smoother.update(reading, now: 3) == 50)
    #expect(smoother.update(60, now: 11) == 55)
  }

  @Test(
    "Nonfinite timestamps cannot start or advance the time interval",
    arguments: [TimeInterval.nan, .infinity, -.infinity])
  func invalidTime(now: TimeInterval) {
    let smoother = TemperatureSmoother(tau: 20)
    #expect(smoother.update(40, now: now) == nil)
    smoother.update(50, now: 0)
    #expect(smoother.update(90, now: now) == 50)
    #expect(smoother.update(60, now: 2) == 51)
  }

  @Test("Repeated and earlier timestamps leave the interval unchanged")
  func nonAdvancingTime() {
    let smoother = TemperatureSmoother(tau: 20)
    smoother.update(50, now: 10)
    #expect(smoother.update(90, now: 10) == 50)
    #expect(smoother.update(90, now: 5) == 50)
    #expect(smoother.update(60, now: 12) == 51)
  }

  @Test("Reset clears the previous temperature and timestamp")
  func resetClearsState() {
    let smoother = TemperatureSmoother(tau: 20)
    smoother.update(50, now: 10)
    smoother.reset()
    #expect(smoother.update(nil, now: 0) == nil)
    #expect(smoother.update(20, now: 1) == 20)
  }
}
