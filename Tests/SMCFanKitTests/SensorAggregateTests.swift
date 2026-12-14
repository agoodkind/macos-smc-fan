//
//  SensorAggregateTests.swift
//  SMCFanKitTests
//
//  Created by Alexander Goodkind <alex@goodkind.io> on 2026-09-11.
//  Copyright © 2026, all rights reserved.
//

import SMCFanKit
import Testing

@Suite("SensorAggregate")
struct SensorAggregateTests {
  @Test("The average excludes readings from power-gated cores")
  func gatedCoresExcluded() throws {
    // On a Mac16,7, the two efficiency cores reported about 60 °C while six
    // inactive performance cores reported temperatures below 4 °C.
    let readings: [Float] = [60.41, 59.49, 3.4, 2.2, 3.4, 2.2, 2.2, 3.4]
    let average = try #require(SensorAggregate.average(readings))
    #expect(abs(average - 59.95) < 0.01)
  }

  @Test("The average includes every plausible reading")
  func allActiveAveraged() {
    #expect(SensorAggregate.average([70, 72, 68, 66]) == 69)
  }

  @Test("The average returns nil without plausible readings")
  func unavailableReadings() {
    #expect(SensorAggregate.average([]) == nil)
    #expect(SensorAggregate.average([2.2, 3.4, 0, -1, 10, 150, 999]) == nil)
    #expect(SensorAggregate.average([.nan, .infinity, -.infinity]) == nil)
  }

  @Test("The average excludes both limits and nonfinite readings")
  func exclusiveBounds() {
    #expect(SensorAggregate.average([10, 11, 50, 149, 150, .nan, .infinity, -.infinity]) == 70)
    #expect(SensorAggregate.average([5, 10, 50], floorC: 5) == 30)
  }

  @Test(
    "A nonfinite floor or an empty range makes the average unavailable",
    arguments: [Float.nan, .infinity, -.infinity, 150, 151])
  func invalidFloor(floorC: Float) {
    #expect(SensorAggregate.average([50], floorC: floorC) == nil)
  }
}
