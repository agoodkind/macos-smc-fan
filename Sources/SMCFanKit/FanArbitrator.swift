//
//  FanArbitrator.swift
//  SMCFanKit
//
//  Created by Alexander Goodkind <alex@goodkind.io> on 2026-04-21.
//  Copyright © 2026, all rights reserved.
//

import AppLog
import Foundation

private let log = AppLog.make(category: "FanArbitrator")

/// Each fan has one owner. A competing client can claim it at equal or higher priority.
public struct FanOwnerState: Sendable {
  public let clientID: ObjectIdentifier
  public let clientName: String
  public let priority: Int
  public var lastWriteAt: Date

  public init(
    clientID: ObjectIdentifier,
    clientName: String,
    priority: Int,
    lastWriteAt: Date
  ) {
    self.clientID = clientID
    self.clientName = clientName
    self.priority = priority
    self.lastWriteAt = lastWriteAt
  }
}

/// Each row identifies a fan's owner and reports its claim age in seconds.
public struct FanOwnershipSnapshotRow: Sendable {
  public let fanIndex: UInt
  public let clientName: String
  public let priority: Int
  public let ageSeconds: TimeInterval

  public init(
    fanIndex: UInt,
    clientName: String,
    priority: Int,
    ageSeconds: TimeInterval
  ) {
    self.fanIndex = fanIndex
    self.clientName = clientName
    self.priority = priority
    self.ageSeconds = ageSeconds
  }
}

public enum ClaimDecision: Sendable {
  case accepted(clientName: String)
  case rejected(ownerName: String, ownerPriority: Int)
}

/// `FanArbitrator` manages ownership inside a privileged helper without opening XPC connections
/// or starting threads. Callers supply a stable `clientID`, typically an `ObjectIdentifier` for an
/// `NSXPCConnection`, and can register a human-readable name with `registerClientName`.
public final class FanArbitrator: @unchecked Sendable {
  private let ownerTTL: TimeInterval
  private let lock = NSLock()
  private var clientNames: [ObjectIdentifier: String] = [:]
  private var fanOwners: [UInt: FanOwnerState] = [:]

  public init(ownerTTL: TimeInterval = 10) {
    self.ownerTTL = ownerTTL
    log.notice(
      "arbitrator.init owner_ttl=\(ownerTTL, privacy: .public)"
    )
  }

  /// Associate a human-readable name with a client connection. Repeating a registration with identical values is safe.
  public func registerClientName(_ name: String, for id: ObjectIdentifier) {
    self.lock.lock()
    self.clientNames[id] = name
    self.lock.unlock()
  }

  /// Remove a disconnected client's name and release its fans.
  public func cleanupClient(id: ObjectIdentifier) {
    self.lock.lock()
    let name = self.clientNames.removeValue(forKey: id) ?? "<unknown>"
    var releasedFans: [UInt] = []
    for (fan, state) in self.fanOwners where state.clientID == id {
      self.fanOwners.removeValue(forKey: fan)
      releasedFans.append(fan)
    }
    self.lock.unlock()
    if !releasedFans.isEmpty {
      log.info(
        "arbitrator.ownership_released client=\(name, privacy: .public) fans=\(releasedFans.map { String($0) }.joined(separator: ","), privacy: .public)"
      )
    }
  }

  /// Release ownership of a single fan if its caller owns it. An accepted `setFanAuto`
  /// releases ownership immediately, before `ownerTTL` expires.
  public func releaseOwnership(fan: UInt, clientID: ObjectIdentifier) {
    self.lock.lock()
    if let state = self.fanOwners[fan], state.clientID == clientID {
      self.fanOwners.removeValue(forKey: fan)
    }
    self.lock.unlock()
  }

  /// Record a claim unless another client has an unexpired claim with higher priority.
  /// A claim expires after `ownerTTL` seconds without a new claim for that fan.
  public func decideClaim(
    fan: UInt,
    priority: Int,
    clientID: ObjectIdentifier,
    now: Date = Date()
  ) -> ClaimDecision {
    self.lock.lock()
    let clientName = self.clientNames[clientID] ?? "<unregistered>"
    let existing = self.fanOwners[fan]

    if let state = existing,
      state.clientID != clientID,
      now.timeIntervalSince(state.lastWriteAt) < self.ownerTTL,
      priority < state.priority
    {
      self.lock.unlock()
      return .rejected(ownerName: state.clientName, ownerPriority: state.priority)
    }

    self.fanOwners[fan] = FanOwnerState(
      clientID: clientID,
      clientName: clientName,
      priority: priority,
      lastWriteAt: now
    )
    self.lock.unlock()
    return .accepted(clientName: clientName)
  }

  /// Return a diagnostic snapshot of fans with owner records, sorted by fan index.
  public func getOwnershipSnapshot(now: Date = Date()) -> [FanOwnershipSnapshotRow] {
    self.lock.lock()
    let snapshot = self.fanOwners.map { fan, state in
      FanOwnershipSnapshotRow(
        fanIndex: fan,
        clientName: state.clientName,
        priority: state.priority,
        ageSeconds: now.timeIntervalSince(state.lastWriteAt)
      )
    }
    self.lock.unlock()
    return snapshot.sorted { $0.fanIndex < $1.fanIndex }
  }
}
