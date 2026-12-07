//
//  SMCFanHelper+BatchRead.swift
//  SMCFan
//
//  Created by Alexander Goodkind <alex@goodkind.io> on 2026-07-27.
//  Copyright © 2026, all rights reserved.
//

import SMCFanKit
import SMCKit

// MARK: - Connection and batch key reads

extension SMCFanHelper {
  // Both individual requests and batch reads use this connection setup.
  func ensureConnected() throws {
    if fanController == nil {
      let conn = try SMCConnection()
      fanController = FanController(connection: conn)
      log.debug("smc.connection.established")
    }
  }

  // Keep this implementation internal. Its public `smcReadKeys` method delegates here to
  // satisfy SwiftLint's extension access rules.
  func batchReadKeys(_ keys: [String], reply: ([Bool], [Float], [String]) -> Void) {
    var successes: [Bool] = []
    var values: [Float] = []
    var errors: [String] = []
    successes.reserveCapacity(keys.count)
    values.reserveCapacity(keys.count)
    errors.reserveCapacity(keys.count)

    do {
      try ensureConnected()
    } catch {
      log.error(
        "smc.keys.read.connect.failed error=\(error.localizedDescription, privacy: .public)"
      )
      reply(
        [Bool](repeating: false, count: keys.count),
        [Float](repeating: 0, count: keys.count),
        [String](repeating: error.localizedDescription, count: keys.count)
      )
      return
    }

    guard let fanController else {
      reply(
        [Bool](repeating: false, count: keys.count),
        [Float](repeating: 0, count: keys.count),
        [String](repeating: "Connection not established", count: keys.count)
      )
      return
    }

    var failedCount = 0
    for key in keys {
      do {
        let (value, size) = try fanController.connection.readKey(key)
        values.append(SMCDataFormat.float(from: value, size: size))
        successes.append(true)
        errors.append("")
      } catch {
        // Return individual errors to callers and log one failure count per batch.
        // Per-key logging previously produced 49,030 log lines in one hour for a polling client.
        failedCount += 1
        successes.append(false)
        values.append(0)
        errors.append(error.localizedDescription)
        continue
      }
    }

    log.debug(
      "smc.keys.read count=\(keys.count, privacy: .public) failed=\(failedCount, privacy: .public)"
    )
    reply(successes, values, errors)
  }
}
