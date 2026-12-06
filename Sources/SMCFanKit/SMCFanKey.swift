//
//  SMCFanKey.swift
//  SMCFanKit
//
//  Created by Alexander Goodkind <alex@goodkind.io> on 2026-04-14.
//  Copyright © 2026, all rights reserved.
//

import Foundation

// MARK: - Fan Key Constants

/// Use these keys to read fan speeds and set fan targets and modes.
public enum SMCFanKey {
  public static let count = "FNum"
  public static let actual = "F%dAc"
  public static let target = "F%dTg"
  public static let minimum = "F%dMn"
  public static let maximum = "F%dMx"
  public static let forceTest = "Ftst"

  // Hardware can expose either spelling of the mode key.
  public static let modeLower = "F%dmd"
  public static let modeUpper = "F%dMd"

  /// Substitute the zero-based fan index for `%d`. For example, fan 0 uses `F0Ac` for actual RPM.
  public static func key(_ template: String, fan: Int) -> String {
    String(format: template, fan)
  }
}
