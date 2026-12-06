//
//  SMCDataFormat.swift
//  SMCKit
//
//  Created by Alexander Goodkind <alex@goodkind.io> on 2026-01-18.
//  Copyright © 2026, all rights reserved.
//

import Foundation

// MARK: - SMC Data Format Conversions

/// Use these conversions to read or write numeric SMC key values.
///
/// SMC integer and fixed-point values use big-endian byte order. Intel Macs store
/// fan speeds as two-byte `fpe2` values in quarter RPM units. Apple silicon Macs
/// store fan speeds as four-byte, little-endian IEEE 754 floats (`flt`).
public enum SMCDataFormat: Sendable {

  // MARK: - Float / Fixed-Point

  public static func float(from bytes: [UInt8], size: UInt32) -> Float {
    if size == 4, bytes.count >= 4 {
      return bytes.withUnsafeBytes { $0.loadUnaligned(as: Float.self) }
    }
    if bytes.count >= 2 {
      let raw = uint16(from: bytes)
      return Float(raw) / 4.0
    }
    return 0
  }

  public static func bytes(from value: Float, size: UInt32) -> [UInt8] {
    var result = [UInt8](repeating: 0, count: Int(size))
    if size == 4 {
      withUnsafeBytes(of: value) { bytes in
        for index in 0..<4 { result[index] = bytes[index] }
      }
    } else {
      let raw = UInt16(value * 4.0)
      result[0] = UInt8(raw >> 8)
      result[1] = UInt8(raw & 0xFF)
    }
    return result
  }

  // MARK: - Unsigned Integers

  public static func uint8(from bytes: [UInt8]) -> UInt8 {
    guard !bytes.isEmpty else { return 0 }
    return bytes[0]
  }

  public static func uint16(from bytes: [UInt8]) -> UInt16 {
    guard bytes.count >= 2 else { return 0 }
    return bytes.withUnsafeBytes { rawBuffer in
      UInt16(bigEndian: rawBuffer.loadUnaligned(as: UInt16.self))
    }
  }

  public static func uint32(from bytes: [UInt8]) -> UInt32 {
    guard bytes.count >= 4 else { return 0 }
    return bytes.withUnsafeBytes { rawBuffer in
      UInt32(bigEndian: rawBuffer.loadUnaligned(as: UInt32.self))
    }
  }
}
