//
//  SMCFanConfiguration.swift
//  SMCFanApp
//
//  Created by Alexander Goodkind <alex@goodkind.io> on 2026-01-18.
//  Copyright © 2026, all rights reserved.
//

import Foundation

public struct SMCFanConfiguration: Sendable {
  /// Identifies the privileged helper that launchd runs as a daemon.
  public let helperBundleID: String
  /// Identifies the smcd launch agent that arbitrates fan control.
  public let smcdBundleID: String

  public init(helperBundleID: String, smcdBundleID: String = "io.goodkind.smcd") {
    self.helperBundleID = helperBundleID
    self.smcdBundleID = smcdBundleID
  }

  /// Uses the bundle identifiers from the build settings.
  public static let `default` = SMCFanConfiguration(
    helperBundleID: generatedHelperBundleID
  )
}
