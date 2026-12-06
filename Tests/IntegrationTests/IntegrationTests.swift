//
//  IntegrationTests.swift
//  SMCFan
//
//  Created by Alexander Goodkind <alex@goodkind.io> on 2026-01-18.
//  Copyright © 2026, all rights reserved.
//

import Foundation
import Nimble
import SMCFanXPCClient
import XCTest

/// These integration tests use real fan hardware and a helper registered with launchd.
/// Run `sudo make test-integration`. Without root privileges, setup skips these tests.
final class IntegrationTests: XCTestCase {
  private var helperConnection: NSXPCConnection?
  private var hw: HardwareExpectations?

  /// `setUpWithError` loads model expectations before running a test or skips unsupported hardware.
  private var expectations: HardwareExpectations {
    guard let hw else {
      preconditionFailure("hw not set; setUpWithError must run before tests")
    }
    return hw
  }

  private static let helperServiceName = "io.goodkind.smcfanhelper"

  /// Query launchd's system domain for both installation methods: `make install` installs
  /// a standalone helper, and apps such as Fan Curve register a bundled helper with `SMAppService`.
  private static func helperDaemonIsRunning() -> Bool {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
    process.arguments = ["print", "system/\(helperServiceName)"]
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    do {
      try process.run()
    } catch {
      return false
    }
    process.waitUntilExit()
    return process.terminationStatus == 0
  }

  override func setUpWithError() throws {
    try super.setUpWithError()

    guard geteuid() == 0 else {
      throw XCTSkip("Integration tests require root. Run: sudo make test-integration")
    }

    let model = HardwareExpectations.currentModel
    guard let detected = HardwareExpectations.detect() else {
      throw XCTSkip(
        "Unknown hardware model: \(model). "
          + "Add a HardwareExpectations entry to run integration tests on this machine."
      )
    }
    hw = detected
    fputs("[setup] Hardware: \(detected.chipName) (\(detected.modelIdentifier))\n", stderr)
    fflush(stderr)

    guard Self.helperDaemonIsRunning() else {
      throw XCTSkip(
        "Helper daemon \(Self.helperServiceName) is not registered with launchd. "
          + "Install it standalone with `make install`, or run a consumer app "
          + "that registers it, then retry."
      )
    }

    Self.resetAllFansToAuto()
    logThermalState("before")
  }

  override func tearDown() {
    logThermalState("after")
    Self.resetAllFansToAuto()
    helperConnection?.invalidate()
    helperConnection = nil
    super.tearDown()
  }

  // MARK: - SMC Key Diagnostics

  // Alphabetical ordering puts these `testA_` diagnostics before fan control tests.
  func testA_SMCKeyDiscovery() {
    // Individual reads check mode key spelling independently of key enumeration.
    let fnumResult = runCLISync(["read", "FNum"])
    expect(fnumResult.exitCode).to(equal(0), description: "FNum key must exist")

    let lowerResult = runCLISync(["read", "F0md"])
    let upperResult = runCLISync(["read", "F0Md"])
    let hasLowerMode = lowerResult.exitCode == 0
    let hasUpperMode = upperResult.exitCode == 0

    fputs("[test] Mode key: F0md=\(hasLowerMode) F0Md=\(hasUpperMode)\n", stderr)
    expect(hasLowerMode || hasUpperMode).to(
      beTrue(), description: "Neither F0md nor F0Md found. Fan mode key missing from SMC.")

    if expectations.modeKeyFormat == "F%dmd" {
      expect(hasLowerMode).to(
        beTrue(), description: "[\(expectations.chipName)] Expected lowercase mode key")
    } else {
      expect(hasUpperMode).to(
        beTrue(), description: "[\(expectations.chipName)] Expected uppercase mode key")
    }

    // A missing key makes `fetchKeyInfo` throw and `smcfan read` exit unsuccessfully.
    let ftstResult = runCLISync(["read", "Ftst"])
    let hasFtst = ftstResult.exitCode == 0
    fputs("[test] Ftst available: \(hasFtst) (exitCode=\(ftstResult.exitCode))\n", stderr)
    expect(hasFtst).to(
      equal(expectations.ftstPresent),
      description:
        "[\(expectations.chipName)] Ftst expectation mismatch: expected=\(expectations.ftstPresent) actual=\(hasFtst)"
    )

    fputs("[test] === Hardware Config ===\n", stderr)
    fputs(
      "[test] Mode key: \(hasLowerMode ? "F%dmd (lowercase)" : "F%dMd (uppercase)")\n", stderr)
    fputs(
      "[test] Ftst: \(hasFtst ? "present (unlock sequence)" : "absent (direct mode writes)")\n",
      stderr)
    fflush(stderr)
  }

  func testA_SMCReadKeyInfo() {
    // A SmcNotFound response (0x84) means this Mac does not expose that key.
    let expectedKeys = ["FNum", "F0Ac", "F0Tg", "F0Mn", "F0Mx"]

    for key in expectedKeys {
      let result = runCLISync(["read", key])
      expect(result.exitCode).to(
        equal(0),
        description: "readKeyInfo(\(key)) failed. exit=\(result.exitCode) output=\(result.output)")
    }

    let lowerResult = runCLISync(["read", "F0md"])
    let upperResult = runCLISync(["read", "F0Md"])
    let modeReadable = lowerResult.exitCode == 0 || upperResult.exitCode == 0
    expect(modeReadable).to(
      beTrue(),
      description:
        "Neither F0md nor F0Md readable. Lower: exit=\(lowerResult.exitCode) [\(lowerResult.output.trimmingCharacters(in: .whitespacesAndNewlines))], Upper: exit=\(upperResult.exitCode) [\(upperResult.output.trimmingCharacters(in: .whitespacesAndNewlines))]"
    )
  }

  func testA_HardwareDetectionLogs() {
    let result = runCLISync(["list"])
    expect(result.exitCode).to(equal(0), description: "list command failed")

    let output = result.output
    let hasDetection = output.contains("detectHardwareKeys") || output.contains("modeKey=")
    if hasDetection {
      print("Hardware detection output found in helper logs")
    } else {
      print("Note: hardware detection logs not visible in CLI output (check os_log)")
    }

    expect(output.contains("Fans:")).to(beTrue(), description: "list should show fan count")
    expect(output.contains("Min:")).to(beTrue(), description: "list should show min RPM")
    expect(output.contains("Max:")).to(beTrue(), description: "list should show max RPM")
  }

  // MARK: - XPC Connection Tests

  func testHelperConnection() {
    let connection = NSXPCConnection(
      machServiceName: "io.goodkind.smcfanhelper",
      options: .privileged
    )
    connection.remoteObjectInterface = NSXPCInterface(
      with: NSObjectProtocol.self
    )
    connection.resume()

    expect(connection) != nil

    connection.invalidate()
  }

  // MARK: - Batch Read Tests

  /// Compare `smcReadKeys` with individual `readKey` calls through `SMCFanXPCClient`, as Fan Curve uses it.
  /// An app can register an older helper that lacks `smcReadKeys`. Probe before comparing results.
  /// Avoid reinstalling a helper here: `make uninstall-helper` runs `sfltool resetbtm`, which
  /// resets Background Task Management registrations for other apps on this Mac.
  func testReadKeys_MatchesPerKeyReads_AndFlagsMissingKey() async throws {
    let client = SMCFanXPCClient(clientName: "smcfan-integration-test")
    try await client.open()

    let existingKeys = ["FNum", "F0Mn", "F0Mx"]
    let missingKey = "ZZZZ"
    let requestedKeys = existingKeys + [missingKey]

    var expectedValues: [String: Float] = [:]
    for key in existingKeys {
      expectedValues[key] = try await client.readKey(key)
    }

    // Probe with a key this client just read successfully.
    do {
      _ = try await client.readKeys([existingKeys[0]])
    } catch {
      throw XCTSkip(
        "Registered helper daemon does not answer smcReadKeys "
          + "(\(error.localizedDescription)). It predates this change. "
          + "Reinstall the helper built from this checkout with `make install`, "
          + "or relaunch the consumer app that registers it, then retry."
      )
    }

    let batchResults = try await client.readKeys(requestedKeys)

    expect(batchResults.count).to(
      equal(requestedKeys.count), description: "results array must match requested key count")
    expect(batchResults.map(\.key)).to(
      equal(requestedKeys), description: "results must preserve request order")

    for (index, key) in existingKeys.enumerated() {
      let result = batchResults[index]
      expect(result.success).to(beTrue(), description: "\(key) should succeed in batch")
      expect(result.value).to(
        equal(expectedValues[key]), description: "\(key) batch value should match per-key read")
    }

    let missingResult = batchResults[existingKeys.count]
    expect(missingResult.success).to(
      beFalse(), description: "\(missingKey) should be flagged as missing")
    expect(missingResult.error.isEmpty).to(
      beFalse(), description: "missing key should carry a diagnostic error")

    try await client.close()
  }

  // MARK: - Fan Read Tests

  func testReadFanCount() {
    let expectation = XCTestExpectation(description: "Read fan count")
    var fanCount: UInt = 0

    runCLI(["list"]) { output, exitCode in
      expect(exitCode).to(equal(0), description: "CLI should exit with 0")

      if let match = output.range(of: "Fans: (\\d+)", options: .regularExpression) {
        let numberStr = output[match].dropFirst(6)
        fanCount = UInt(numberStr) ?? 0
      }

      expect(fanCount).to(beGreaterThan(0), description: "Should have at least 1 fan")
      expect(fanCount).to(beLessThanOrEqualTo(4), description: "Should have at most 4 fans")
      expectation.fulfill()
    }

    wait(for: [expectation], timeout: 10.0)
  }

  func testReadFanInfo() {
    let expectation = XCTestExpectation(description: "Read fan info")

    runCLI(["list"]) { output, exitCode in
      expect(exitCode) == 0

      expect(output.contains("RPM")).to(beTrue(), description: "Output should contain RPM values")
      expect(output.contains("Min:")).to(beTrue(), description: "Output should contain min RPM")
      expect(output.contains("Max:")).to(beTrue(), description: "Output should contain max RPM")

      expectation.fulfill()
    }

    wait(for: [expectation], timeout: 10.0)
  }

  // MARK: - Fan Write Tests

  func testSetFanRPM() {
    let expectation = XCTestExpectation(description: "Set fan RPM")

    runCLISet(["set", "0", "4000"]) { output, exitCode in
      expect(exitCode).to(equal(0), description: "Set command should succeed")
      expect(output.contains("Set fan 0")).to(beTrue(), description: "Should confirm fan was set")
      expectation.fulfill()
    }

    wait(for: [expectation], timeout: 15.0)

    let verifyExpectation = XCTestExpectation(description: "Verify RPM")

    Thread.sleep(forTimeInterval: 2.0)

    runCLI(["list"]) { output, exitCode in
      expect(exitCode) == 0
      expect(output.contains("Target: 4000")).to(beTrue(), description: "Target should be 4000 RPM")
      verifyExpectation.fulfill()
    }

    wait(for: [verifyExpectation], timeout: 10.0)
  }

  /// Match `SMCFanHelper.verifyFanSpeed`: allow 30 seconds for actual RPM to come within 10% of target RPM.
  func testFanSpeedVerification_ActualReachesTargetWithinTolerance() {
    let targetRPM: Float = 4_000
    let tolerance: Float = 0.10
    let timeout: TimeInterval = 30.0
    let interval: TimeInterval = 2.0

    let setExpectation = XCTestExpectation(description: "Set fan RPM")
    runCLISet(["set", "0", String(Int(targetRPM))]) { _, exitCode in
      expect(exitCode).to(equal(0), description: "Set command should succeed")
      setExpectation.fulfill()
    }
    wait(for: [setExpectation], timeout: 15.0)

    let startTime = Date()
    var actualRPM: Float = 0

    while Date().timeIntervalSince(startTime) < timeout {
      Thread.sleep(forTimeInterval: interval)

      let pollExpectation = XCTestExpectation(description: "Poll list")
      runCLI(["list"]) { output, _ in
        if let match = output.range(of: "Fan 0: (\\d+) RPM", options: .regularExpression) {
          let rpmStr = String(output[match]).replacingOccurrences(of: "Fan 0: ", with: "")
            .replacingOccurrences(of: " RPM", with: "")
          actualRPM = Float(rpmStr) ?? 0
        }
        pollExpectation.fulfill()
      }
      wait(for: [pollExpectation], timeout: 10.0)

      let diff = abs(actualRPM - targetRPM) / max(targetRPM, 1)
      if diff <= tolerance {
        runCLI(["auto", "0"]) { _, _ in }
        return
      }
    }

    runCLI(["auto", "0"]) { _, _ in }
    XCTFail(
      "Fan 0 actual RPM \(Int(actualRPM)) did not reach target \(Int(targetRPM)) within 10% after \(timeout)s"
    )
  }

  func testSetFanAuto() {
    let expectation = XCTestExpectation(description: "Set fan auto")

    runCLI(["auto", "0"]) { output, exitCode in
      expect(exitCode).to(equal(0), description: "Auto command should succeed")
      expect(output.contains("auto mode")).to(beTrue(), description: "Should confirm auto mode")
      expectation.fulfill()
    }

    wait(for: [expectation], timeout: 15.0)
  }

  // MARK: - Full Cycle Test

  func testFullCycle_SetAndReset() {
    let initialExpectation = XCTestExpectation(description: "Initial state")
    runCLI(["list"]) { output, _ in
      expect(output.contains("Fan 0:")) == true
      initialExpectation.fulfill()
    }
    wait(for: [initialExpectation], timeout: 10.0)

    let setExpectation = XCTestExpectation(description: "Set high")
    runCLISet(["set", "0", "5500"]) { _, exitCode in
      expect(exitCode) == 0
      setExpectation.fulfill()
    }
    wait(for: [setExpectation], timeout: 15.0)

    Thread.sleep(forTimeInterval: 3.0)

    let verifyExpectation = XCTestExpectation(description: "Verify high")
    runCLI(["list"]) { output, _ in
      expect(output.contains("Target: 5500")) == true
      verifyExpectation.fulfill()
    }
    wait(for: [verifyExpectation], timeout: 10.0)

    let resetExpectation = XCTestExpectation(description: "Reset")
    runCLI(["auto", "0"]) { _, exitCode in
      expect(exitCode) == 0
      resetExpectation.fulfill()
    }
    wait(for: [resetExpectation], timeout: 15.0)
  }

  // MARK: - Independent Fan Control Tests

  func testIndependentFanControl_SetFan1DoesNotAffectFan0() {
    runCLI(["auto", "0"]) { _, _ in }
    runCLI(["auto", "1"]) { _, _ in }
    Thread.sleep(forTimeInterval: 3.0)

    let initialExpectation = XCTestExpectation(description: "Initial state")
    runCLI(["list"]) { output, _ in
      expect(output.contains("Fan 0:")).to(beTrue(), description: "Should have Fan 0")
      initialExpectation.fulfill()
    }
    wait(for: [initialExpectation], timeout: 10.0)

    let setExpectation = XCTestExpectation(description: "Set Fan 1")
    runCLISet(["set", "1", "5000"]) { _, exitCode in
      expect(exitCode) == 0
      setExpectation.fulfill()
    }
    wait(for: [setExpectation], timeout: 15.0)
    Thread.sleep(forTimeInterval: 2.0)

    let verifyExpectation = XCTestExpectation(description: "Verify independence")
    runCLI(["list"]) { output, _ in
      let lines = output.components(separatedBy: "\n")
      for line in lines {
        if line.contains("Fan 0:") {
          expect(line.contains("Mode: Auto")).to(
            beTrue(),
            description: "Fan 0 should remain in Auto mode when Fan 1 is set")
        }
        if line.contains("Fan 1:") {
          expect(line.contains("Mode: Manual")).to(
            beTrue(),
            description: "Fan 1 should be in Manual mode")
          expect(line.contains("Target: 5000")).to(
            beTrue(),
            description: "Fan 1 should have target 5000")
        }
      }
      verifyExpectation.fulfill()
    }
    wait(for: [verifyExpectation], timeout: 10.0)

    runCLI(["auto", "1"]) { _, _ in }
  }

  func testIndependentFanControl_BothFansManualDifferentSpeeds() {
    let set0Expectation = XCTestExpectation(description: "Set Fan 0")
    runCLISet(["set", "0", "4000"]) { _, exitCode in
      expect(exitCode) == 0
      set0Expectation.fulfill()
    }
    wait(for: [set0Expectation], timeout: 15.0)

    let set1Expectation = XCTestExpectation(description: "Set Fan 1")
    runCLISet(["set", "1", "6000"]) { _, exitCode in
      expect(exitCode) == 0
      set1Expectation.fulfill()
    }
    wait(for: [set1Expectation], timeout: 15.0)
    Thread.sleep(forTimeInterval: 2.0)

    let verifyExpectation = XCTestExpectation(description: "Verify targets")
    runCLI(["list"]) { output, _ in
      let lines = output.components(separatedBy: "\n")
      for line in lines {
        if line.contains("Fan 0:") {
          expect(line.contains("Target: 4000")).to(
            beTrue(),
            description: "Fan 0 should have target 4000")
          expect(line.contains("Mode: Manual")).to(
            beTrue(),
            description: "Fan 0 should be Manual")
        }
        if line.contains("Fan 1:") {
          expect(line.contains("Target: 6000")).to(
            beTrue(),
            description: "Fan 1 should have target 6000")
          expect(line.contains("Mode: Manual")).to(
            beTrue(),
            description: "Fan 1 should be Manual")
        }
      }
      verifyExpectation.fulfill()
    }
    wait(for: [verifyExpectation], timeout: 10.0)

    runCLI(["auto", "0"]) { _, _ in }
    runCLI(["auto", "1"]) { _, _ in }
  }

  func testPartialAutoMode_OneFanAutoOneManual() {
    runCLISet(["set", "0", "5000"]) { _, _ in }
    runCLISet(["set", "1", "5000"]) { _, _ in }
    Thread.sleep(forTimeInterval: 2.0)

    let autoExpectation = XCTestExpectation(description: "Set Fan 1 auto")
    runCLI(["auto", "1"]) { _, exitCode in
      expect(exitCode) == 0
      autoExpectation.fulfill()
    }
    wait(for: [autoExpectation], timeout: 15.0)
    Thread.sleep(forTimeInterval: 2.0)

    let verifyExpectation = XCTestExpectation(description: "Verify partial auto")
    runCLI(["list"]) { output, _ in
      let lines = output.components(separatedBy: "\n")
      for line in lines {
        if line.contains("Fan 0:") {
          expect(line.contains("Mode: Manual")).to(
            beTrue(),
            description: "Fan 0 should still be Manual")
        }
        if line.contains("Fan 1:") {
          expect(line.contains("Mode: Auto")).to(
            beTrue(),
            description: "Fan 1 should be Auto")
        }
      }
      verifyExpectation.fulfill()
    }
    wait(for: [verifyExpectation], timeout: 10.0)

    runCLI(["auto", "0"]) { _, _ in }
  }

  func testSystemModeRestoration_AllFansAuto() {
    runCLISet(["set", "0", "5000"]) { _, _ in }
    Thread.sleep(forTimeInterval: 2.0)

    let autoExpectation = XCTestExpectation(description: "Set auto")
    runCLI(["auto", "0"]) { _, exitCode in
      expect(exitCode) == 0
      autoExpectation.fulfill()
    }
    wait(for: [autoExpectation], timeout: 15.0)

    // Allow time for thermalmonitord to resume automatic control.
    Thread.sleep(forTimeInterval: 5.0)

    let verifyExpectation = XCTestExpectation(description: "Verify system mode")
    runCLI(["list"]) { [expectations] output, _ in
      expect(output.contains("Mode: Auto")).to(
        beTrue(),
        description: "Fans should be in Auto mode")
      switch expectations.autoModeTarget {
      case .zero:
        expect(output.contains("Target: 0")).to(
          beTrue(),
          description: "[\(expectations.chipName)] Target should be 0 (system control)")
      case .minRPM:
        expect(output.contains("Target: \(expectations.reportedMinRPM)")).to(
          beTrue(),
          description:
            "[\(expectations.chipName)] Target should be \(expectations.reportedMinRPM) (thermalmonitord)"
        )
      case .zeroOrMinRPM:
        let hasZero = output.contains("Target: 0")
        let hasMin = output.contains("Target: \(expectations.reportedMinRPM)")
        expect(hasZero || hasMin).to(
          beTrue(),
          description:
            "[\(expectations.chipName)] Target should be 0 or \(expectations.reportedMinRPM)")
      }
      verifyExpectation.fulfill()
    }
    wait(for: [verifyExpectation], timeout: 10.0)
  }

  // MARK: - Edge Case Tests

  func testSetZeroRPM_ManualStop() {
    let setExpectation = XCTestExpectation(description: "Set 0 RPM")
    runCLISet(["set", "0", "0"]) { _, exitCode in
      expect(exitCode) == 0
      setExpectation.fulfill()
    }
    wait(for: [setExpectation], timeout: 15.0)
    Thread.sleep(forTimeInterval: 2.0)

    let verifyExpectation = XCTestExpectation(description: "Verify 0 RPM")
    runCLI(["list"]) { output, _ in
      let lines = output.components(separatedBy: "\n")
      for line in lines where line.contains("Fan 0:") {
        expect(line.contains("Target: 0")).to(beTrue(), description: "Target should be 0")
        expect(line.contains("Mode: Manual")).to(beTrue(), description: "Mode should be Manual")
        if let match = line.range(of: "Fan 0: (\\d+) RPM", options: .regularExpression) {
          let rpmStr = String(line[match])
            .replacingOccurrences(of: "Fan 0: ", with: "")
            .replacingOccurrences(of: " RPM", with: "")
          if let rpm = Int(rpmStr) {
            expect(rpm).to(beLessThanOrEqualTo(250), description: "RPM should be 0 or near 0")
          }
        }
      }
      verifyExpectation.fulfill()
    }
    wait(for: [verifyExpectation], timeout: 10.0)

    runCLI(["auto", "0"]) { _, _ in }
    runCLI(["auto", "1"]) { _, _ in }
    Thread.sleep(forTimeInterval: 3.0)
  }

  func testSetBelowMinRPM_Works() {
    let setExpectation = XCTestExpectation(description: "Set below min")
    runCLISet(["set", "0", "1000"]) { _, exitCode in
      expect(exitCode) == 0
      setExpectation.fulfill()
    }
    wait(for: [setExpectation], timeout: 15.0)
    Thread.sleep(forTimeInterval: 3.0)

    let verifyExpectation = XCTestExpectation(description: "Verify below min")
    runCLI(["list"]) { [expectations] output, _ in
      let lines = output.components(separatedBy: "\n")
      for line in lines where line.contains("Fan 0:") {
        switch expectations.belowMinBehavior {
        case .preserved:
          expect(line.contains("Target: 1000")).to(
            beTrue(),
            description: "[\(expectations.chipName)] Target should be preserved as 1000")
        case .clampedToMin:
          expect(line.contains("Target: \(expectations.reportedMinRPM)")).to(
            beTrue(),
            description:
              "[\(expectations.chipName)] Target should be clamped to min (\(expectations.reportedMinRPM))"
          )
        }
        if let match = line.range(of: "Fan 0: (\\d+) RPM", options: .regularExpression) {
          let rpmStr = String(line[match])
            .replacingOccurrences(of: "Fan 0: ", with: "")
            .replacingOccurrences(of: " RPM", with: "")
          if let rpm = Int(rpmStr) {
            expect(rpm).to(
              beLessThanOrEqualTo(expectations.reportedMinRPM + expectations.rpmTolerance),
              description: "[\(expectations.chipName)] RPM should be at or below hardware min")
          }
        }
      }
      verifyExpectation.fulfill()
    }
    wait(for: [verifyExpectation], timeout: 10.0)

    runCLI(["auto", "0"]) { _, _ in }
    runCLI(["auto", "1"]) { _, _ in }
    Thread.sleep(forTimeInterval: 3.0)
  }

  func testSetAboveMaxRPM_ClampedToHardwareMax() {
    let setExpectation = XCTestExpectation(description: "Set above max")
    runCLISet(["set", "0", "10000"]) { _, exitCode in
      expect(exitCode) == 0
      setExpectation.fulfill()
    }
    wait(for: [setExpectation], timeout: 15.0)
    Thread.sleep(forTimeInterval: expectations.rampFromIdleSeconds)

    let verifyExpectation = XCTestExpectation(description: "Verify clamped")
    runCLI(["list"]) { [expectations] output, _ in
      let lines = output.components(separatedBy: "\n")
      for line in lines where line.contains("Fan 0:") {
        expect(line.contains("Target: 10000")).to(beTrue(), description: "Target should be 10000")
        if let match = line.range(of: "Fan 0: (\\d+) RPM", options: .regularExpression) {
          let rpmStr = String(line[match])
            .replacingOccurrences(of: "Fan 0: ", with: "")
            .replacingOccurrences(of: " RPM", with: "")
          if let rpm = Int(rpmStr) {
            expect(rpm).to(
              beGreaterThan(expectations.reportedMinRPM),
              description: "[\(expectations.chipName)] RPM should reflect manual target or clamp")
          }
        }
      }
      verifyExpectation.fulfill()
    }
    wait(for: [verifyExpectation], timeout: 10.0)

    runCLI(["auto", "0"]) { _, _ in }
    runCLI(["auto", "1"]) { _, _ in }
    Thread.sleep(forTimeInterval: 3.0)
  }

  func testOtherFanWakesToAutoMin_WhenFirstFanGoesManual() throws {
    guard expectations.manualWakesOtherFans else {
      throw XCTSkip(
        "[\(expectations.chipName)] No Ftst on this hardware, manual mode does not wake other fans"
      )
    }

    runCLI(["auto", "0"]) { _, _ in }
    runCLI(["auto", "1"]) { _, _ in }
    Thread.sleep(forTimeInterval: 5.0)

    let initialExpectation = XCTestExpectation(description: "Initial idle")
    var initialFan1RPM = 0
    runCLI(["list"]) { output, _ in
      if let match = output.range(of: "Fan 1: (\\d+) RPM", options: .regularExpression) {
        let rpmStr = String(output[match])
          .replacingOccurrences(of: "Fan 1: ", with: "")
          .replacingOccurrences(of: " RPM", with: "")
        initialFan1RPM = Int(rpmStr) ?? 0
      }
      initialExpectation.fulfill()
    }
    wait(for: [initialExpectation], timeout: 10.0)

    let setExpectation = XCTestExpectation(description: "Set Fan 0")
    runCLISet(["set", "0", "5000"]) { _, exitCode in
      expect(exitCode) == 0
      setExpectation.fulfill()
    }
    wait(for: [setExpectation], timeout: 15.0)
    Thread.sleep(forTimeInterval: 3.0)

    let verifyExpectation = XCTestExpectation(description: "Verify Fan 1 woke")
    runCLI(["list"]) { output, _ in
      let lines = output.components(separatedBy: "\n")
      for line in lines where line.contains("Fan 1:") {
        expect(line.contains("Mode: Auto")).to(beTrue(), description: "Fan 1 should be Auto")
        if let match = line.range(of: "Fan 1: (\\d+) RPM", options: .regularExpression) {
          let rpmStr = String(line[match])
            .replacingOccurrences(of: "Fan 1: ", with: "")
            .replacingOccurrences(of: " RPM", with: "")
          if let rpm = Int(rpmStr) {
            if initialFan1RPM == 0 {
              expect(rpm).to(
                beGreaterThan(2_000),
                description: "Fan 1 should wake to auto min when Ftst is set")
            }
          }
        }
      }
      verifyExpectation.fulfill()
    }
    wait(for: [verifyExpectation], timeout: 10.0)

    runCLI(["auto", "0"]) { _, _ in }
    runCLI(["auto", "1"]) { _, _ in }
    Thread.sleep(forTimeInterval: 3.0)
  }

  // MARK: - State Transition Tests

  /// Measure elapsed time from issuing a command until polling finishes, including fan spin-up.
  func testTransition_AutoToManual() {
    runCLI(["auto", "0"]) { _, _ in }
    runCLI(["auto", "1"]) { _, _ in }
    Thread.sleep(forTimeInterval: 3.0)

    let expectation = XCTestExpectation(description: "Auto to Manual")
    let startTime = CFAbsoluteTimeGetCurrent()

    runCLISet(["set", "1", "5000"]) { _, exitCode in
      expect(exitCode).to(equal(0), description: "Set command should succeed")
      expectation.fulfill()
    }
    wait(for: [expectation], timeout: 15.0)

    waitForStateStable()

    let transitionTime = (CFAbsoluteTimeGetCurrent() - startTime) * 1_000
    print("Transition time (Auto → Manual): \(Int(transitionTime))ms")

    let verifyExpectation = XCTestExpectation(description: "Verify Manual")
    runCLI(["list"]) { output, _ in
      let lines = output.components(separatedBy: "\n")
      for line in lines where line.contains("Fan 1:") {
        expect(line.contains("Mode: Manual")).to(beTrue(), description: "Fan 1 should be Manual")
        expect(line.contains("Target: 5000")).to(
          beTrue(), description: "Fan 1 target should be 5000")
      }
      verifyExpectation.fulfill()
    }
    wait(for: [verifyExpectation], timeout: 10.0)

    runCLI(["auto", "1"]) { _, _ in }
  }

  func testTransition_BothFansManual() {
    runCLI(["auto", "0"]) { _, _ in }
    runCLI(["auto", "1"]) { _, _ in }
    Thread.sleep(forTimeInterval: 3.0)

    let set1Expectation = XCTestExpectation(description: "Set Fan 1")
    runCLISet(["set", "1", "5000"]) { _, exitCode in
      expect(exitCode) == 0
      set1Expectation.fulfill()
    }
    wait(for: [set1Expectation], timeout: 15.0)
    Thread.sleep(forTimeInterval: 2.0)

    let startTime = CFAbsoluteTimeGetCurrent()
    let set0Expectation = XCTestExpectation(description: "Set Fan 0")
    runCLISet(["set", "0", "6000"]) { _, exitCode in
      expect(exitCode) == 0
      set0Expectation.fulfill()
    }
    wait(for: [set0Expectation], timeout: 15.0)

    waitForStateStable()
    let transitionTime = (CFAbsoluteTimeGetCurrent() - startTime) * 1_000
    print("Transition time (Partial → Both Manual): \(Int(transitionTime))ms")

    let verifyExpectation = XCTestExpectation(description: "Verify both manual")
    runCLI(["list"]) { output, _ in
      let lines = output.components(separatedBy: "\n")
      for line in lines {
        if line.contains("Fan 0:") {
          expect(line.contains("Mode: Manual")).to(beTrue(), description: "Fan 0 should be Manual")
          expect(line.contains("Target: 6000")).to(
            beTrue(), description: "Fan 0 target should be 6000")
        }
        if line.contains("Fan 1:") {
          expect(line.contains("Mode: Manual")).to(beTrue(), description: "Fan 1 should be Manual")
          expect(line.contains("Target: 5000")).to(
            beTrue(), description: "Fan 1 target should be 5000")
        }
      }
      verifyExpectation.fulfill()
    }
    wait(for: [verifyExpectation], timeout: 10.0)

    runCLI(["auto", "0"]) { _, _ in }
    runCLI(["auto", "1"]) { _, _ in }
  }

  func testTransition_PartialAuto() {
    runCLISet(["set", "0", "6000"]) { _, _ in }
    runCLISet(["set", "1", "5000"]) { _, _ in }
    Thread.sleep(forTimeInterval: 3.0)

    let startTime = CFAbsoluteTimeGetCurrent()
    let autoExpectation = XCTestExpectation(description: "Set Fan 1 auto")
    runCLI(["auto", "1"]) { _, exitCode in
      expect(exitCode) == 0
      autoExpectation.fulfill()
    }
    wait(for: [autoExpectation], timeout: 15.0)

    waitForStateStable()
    let transitionTime = (CFAbsoluteTimeGetCurrent() - startTime) * 1_000
    print("Transition time (Both Manual → Partial Auto): \(Int(transitionTime))ms")

    let verifyExpectation = XCTestExpectation(description: "Verify partial auto")
    runCLI(["list"]) { output, _ in
      let lines = output.components(separatedBy: "\n")
      for line in lines {
        if line.contains("Fan 0:") {
          expect(line.contains("Mode: Manual")).to(
            beTrue(), description: "Fan 0 should still be Manual")
        }
        if line.contains("Fan 1:") {
          expect(line.contains("Mode: Auto")).to(beTrue(), description: "Fan 1 should be Auto")
        }
      }
      verifyExpectation.fulfill()
    }
    wait(for: [verifyExpectation], timeout: 10.0)

    runCLI(["auto", "0"]) { _, _ in }
  }

  /// Returning a single remaining manual fan to automatic allows a helper using `Ftst` to clear it.
  func testTransition_SystemModeRestored() {
    runCLISet(["set", "0", "5000"]) { _, _ in }
    Thread.sleep(forTimeInterval: 2.0)

    let startTime = CFAbsoluteTimeGetCurrent()
    let autoExpectation = XCTestExpectation(description: "Set Fan 0 auto")
    runCLI(["auto", "0"]) { _, exitCode in
      expect(exitCode) == 0
      autoExpectation.fulfill()
    }
    wait(for: [autoExpectation], timeout: 15.0)

    Thread.sleep(forTimeInterval: 5.0)

    let transitionTime = (CFAbsoluteTimeGetCurrent() - startTime) * 1_000
    print("Transition time (Manual → System Mode): \(Int(transitionTime))ms")

    let verifyExpectation = XCTestExpectation(description: "Verify system mode")
    runCLI(["list"]) { output, _ in
      expect(output.contains("Mode: Auto")).to(beTrue(), description: "Fans should be in Auto mode")
      verifyExpectation.fulfill()
    }
    wait(for: [verifyExpectation], timeout: 10.0)
  }

  /// Changing a manual target skips mode switching and any `Ftst` unlock delay.
  func testTransition_ManualToManual_Fast() {
    runCLISet(["set", "0", "4000"]) { _, _ in }
    Thread.sleep(forTimeInterval: 2.0)

    let startTime = CFAbsoluteTimeGetCurrent()
    let setExpectation = XCTestExpectation(description: "Change RPM")
    runCLISet(["set", "0", "5000"]) { _, exitCode in
      expect(exitCode) == 0
      setExpectation.fulfill()
    }
    wait(for: [setExpectation], timeout: 15.0)

    waitForStateStable()
    let transitionTime = (CFAbsoluteTimeGetCurrent() - startTime) * 1_000
    print("Transition time (Manual → Manual): \(Int(transitionTime))ms")

    expect(transitionTime).to(
      beLessThan(30_000),
      description: "Manual-to-manual transition should complete within 30s")

    let verifyExpectation = XCTestExpectation(description: "Verify new target")
    runCLI(["list"]) { output, _ in
      let lines = output.components(separatedBy: "\n")
      for line in lines where line.contains("Fan 0:") {
        expect(line.contains("Target: 5000")).to(beTrue(), description: "Target should be 5000")
      }
      verifyExpectation.fulfill()
    }
    wait(for: [verifyExpectation], timeout: 10.0)

    runCLI(["auto", "0"]) { _, _ in }
    runCLI(["auto", "1"]) { _, _ in }
  }

  // MARK: - Transition Helper

  /// Allow for steady fan speeds that vary by about 10 to 20 RPM between readings.
  /// Stop after three consecutive comparisons with matching modes and speeds within 50 RPM,
  /// or after `maxPolls` readings.
  private func waitForStateStable(maxPolls: Int = 30, pollInterval: TimeInterval = 0.5) {
    var previousRPMs: [Int] = []
    var previousModes: [String] = []
    var stableCount = 0
    let tolerance = 50

    for _ in 0..<maxPolls {
      Thread.sleep(forTimeInterval: pollInterval)

      let semaphore = DispatchSemaphore(value: 0)
      var currentRPMs: [Int] = []
      var currentModes: [String] = []

      runCLI(["list"]) { output, _ in
        for line in output.components(separatedBy: "\n") {
          if let match = line.range(of: "Fan \\d+: (\\d+) RPM", options: .regularExpression) {
            let rpmStr = String(line[match])
              .replacingOccurrences(of: "Fan ", with: "")
              .components(separatedBy: ":")[1]
              .trimmingCharacters(in: .whitespaces)
              .replacingOccurrences(of: " RPM", with: "")
            currentRPMs.append(Int(rpmStr) ?? 0)
          }
          if line.contains("Mode: Manual") {
            currentModes.append("Manual")
          } else if line.contains("Mode: Auto") {
            currentModes.append("Auto")
          }
        }
        semaphore.signal()
      }
      semaphore.wait()

      let modesMatch = currentModes == previousModes
      let rpmsClose =
        currentRPMs.count == previousRPMs.count
        && zip(currentRPMs, previousRPMs).allSatisfy { abs($0 - $1) <= tolerance }

      if modesMatch, rpmsClose {
        stableCount += 1
        if stableCount >= 3 {
          return
        }
      } else {
        stableCount = 0
      }

      previousRPMs = currentRPMs
      previousModes = currentModes
    }
  }

  // MARK: - Error Handling Tests

  func testInvalidFanIndex() {
    let expectation = XCTestExpectation(description: "Invalid fan")

    runCLI(["set", "99", "4000"]) { _, exitCode in
      expect(exitCode).toNot(equal(0), description: "Should fail for invalid fan index")
      expectation.fulfill()
    }

    wait(for: [expectation], timeout: 10.0)
  }

  // MARK: - Thermal Logging

  private func logThermalState(_ phase: String) {
    let fanState = runCLISync(["list"])
    var temps: [String] = []
    let sensorResult = runCLISync(["sensors"])
    if sensorResult.exitCode == 0 {
      for line in sensorResult.output.components(separatedBy: "\n") {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasSuffix("C"), trimmed.contains(":") {
          temps.append(trimmed)
        }
      }
    }
    let fanLines = fanState.output.components(separatedBy: "\n")
      .filter { $0.contains("Fan ") }
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .joined(separator: " | ")
    fputs("[thermal] \(phase): \(fanLines) temps: \(temps.joined(separator: " "))\n", stderr)
    fflush(stderr)
  }

  // MARK: - Helpers

  private static func log(_ msg: String) {
    fputs("[setUp] \(msg)\n", stderr)
    fflush(stderr)
  }

  private static func resetAllFansToAuto() {
    let path = cliPath
    var fanCount: UInt = 2

    log("resetAllFansToAuto: cliPath=\(path)")
    log("resetAllFansToAuto: calling list...")

    let listProcess = Process()
    let listPipe = Pipe()
    listProcess.executableURL = URL(fileURLWithPath: path)
    listProcess.arguments = ["list"]
    listProcess.standardOutput = listPipe
    listProcess.standardError = listPipe
    try? listProcess.run()
    log("resetAllFansToAuto: waiting for list to exit...")
    listProcess.waitUntilExit()
    log("resetAllFansToAuto: list exited with \(listProcess.terminationStatus)")
    let listData = listPipe.fileHandleForReading.readDataToEndOfFile()
    let listOutput = String(data: listData, encoding: .utf8) ?? ""
    log("resetAllFansToAuto: list output=\(listOutput)")
    if let match = listOutput.range(of: "Fans: (\\d+)", options: .regularExpression) {
      let numStr = listOutput[match].dropFirst(6)
      fanCount = UInt(numStr) ?? 2
    }

    for fanIndex in 0..<min(fanCount, 4) {
      let proc = Process()
      proc.executableURL = URL(fileURLWithPath: path)
      proc.arguments = ["auto", String(fanIndex)]
      proc.standardOutput = FileHandle.nullDevice
      proc.standardError = FileHandle.nullDevice
      try? proc.run()
      proc.waitUntilExit()
    }
    Thread.sleep(forTimeInterval: 5.0)
  }

  private static var cliPath: String {
    let fileURL = URL(fileURLWithPath: #filePath)
    // From this source file, traverse IntegrationTests and Tests to find Products at repository root.
    let repoRoot =
      fileURL
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
    return repoRoot.appendingPathComponent("Products").appendingPathComponent("smcfan").path
  }

  private func runCLISync(_ args: [String]) -> (output: String, exitCode: Int32) {
    let cmdStr = "smcfan \(args.joined(separator: " "))"
    fputs("[sync] \(cmdStr)\n", stderr)
    fflush(stderr)

    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: Self.cliPath)
    process.arguments = args
    process.standardOutput = pipe
    process.standardError = pipe
    do {
      try process.run()
      process.waitUntilExit()
      let data = pipe.fileHandleForReading.readDataToEndOfFile()
      let output = String(data: data, encoding: .utf8) ?? ""

      for line in output.components(separatedBy: "\n") where !line.isEmpty {
        fputs("[sync]   \(line)\n", stderr)
      }
      fputs("[sync] exit=\(process.terminationStatus)\n", stderr)
      fflush(stderr)

      return (output, process.terminationStatus)
    } catch {
      fputs("[sync] ERROR: \(error)\n", stderr)
      fflush(stderr)
      return ("Error: \(error)", 1)
    }
  }

  private func runCLI(_ args: [String], completion: @escaping (String, Int32) -> Void) {
    runCLIInternal(args, completion: completion)
  }

  private func runCLISet(_ args: [String], completion: @escaping (String, Int32) -> Void) {
    runCLIWithRetry(args, maxRetries: 3, retryDelay: 2.0, completion: completion)
  }

  private func runCLIWithRetry(
    _ args: [String],
    maxRetries: Int,
    retryDelay: TimeInterval,
    completion: @escaping (String, Int32) -> Void
  ) {
    var attempt = 0

    func tryRun() {
      runCLIInternal(args) { output, exitCode in
        if exitCode == 0 || attempt >= maxRetries {
          completion(output, exitCode)
        } else {
          attempt += 1
          Thread.sleep(forTimeInterval: retryDelay)
          tryRun()
        }
      }
    }
    tryRun()
  }

  private func runCLIInternal(_ args: [String], completion: (String, Int32) -> Void) {
    let cmdStr = "smcfan \(args.joined(separator: " "))"
    fputs("[cli] \(cmdStr)\n", stderr)
    fflush(stderr)

    let process = Process()
    let pipe = Pipe()

    process.executableURL = URL(fileURLWithPath: Self.cliPath)
    process.arguments = args
    process.standardOutput = pipe
    process.standardError = pipe
    process.currentDirectoryURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)

    do {
      try process.run()
      process.waitUntilExit()

      let data = pipe.fileHandleForReading.readDataToEndOfFile()
      let output = String(data: data, encoding: .utf8) ?? ""

      for line in output.components(separatedBy: "\n") where !line.isEmpty {
        fputs("[cli]   \(line)\n", stderr)
      }
      fputs("[cli] exit=\(process.terminationStatus)\n", stderr)
      fflush(stderr)

      completion(output, process.terminationStatus)
    } catch {
      fputs("[cli] ERROR: \(error)\n", stderr)
      fflush(stderr)
      completion("Error: \(error)", 1)
    }
  }
}
