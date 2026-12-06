//
//  SMCConnection.swift
//  SMCKit
//
//  Created by Alexander Goodkind <alex@goodkind.io> on 2026-01-24.
//  Copyright © 2026, all rights reserved.
//

import AppLog
import Foundation
import IOKit

private let log = AppLog.make(category: "SMCConnection")

// MARK: - SMC Interface

/// This class opens an IOKit connection to the Apple System Management Controller (SMC).
public final class SMCConnection: @unchecked Sendable {

  private let connection: io_connect_t

  // MARK: Initialization

  public init() throws {
    var iterator: io_iterator_t = 0
    defer { IOObjectRelease(iterator) }

    let mainPort: mach_port_t
    if #available(macOS 12.0, *) {
      mainPort = kIOMainPortDefault
    } else {
      mainPort = kIOMasterPortDefault
    }

    guard
      IOServiceGetMatchingServices(
        mainPort,
        IOServiceMatching("AppleSMC"),
        &iterator
      ) == kIOReturnSuccess
    else {
      throw SMCError.connectionFailed
    }

    let service = IOIteratorNext(iterator)
    guard service != 0 else {
      throw SMCError.connectionFailed
    }
    defer { IOObjectRelease(service) }

    var conn: io_connect_t = 0
    let openResult = IOServiceOpen(service, mach_task_self_, 0, &conn)
    guard openResult == kIOReturnSuccess else {
      throw SMCError.connectionFailed
    }

    self.connection = conn

    let model = SMCConnection.hardwareModel()
    let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
    log.debug(
      "smc.connected conn=\(conn, privacy: .public) model=\(model, privacy: .public) os=\(osVersion, privacy: .public)"
    )
  }

  deinit {
    IOServiceClose(connection)
  }

  // MARK: Public Interface

  /// Read an SMC key as raw bytes with its reported size.
  public func readKey(_ key: String) throws -> (bytes: [UInt8], size: UInt32) {
    let (param, output) = try fetchKeyInfo(key)

    let dataSize = output.keyInfo.dataSize
    var readParam = param
    readParam.keyInfo.dataSize = dataSize
    readParam.data8 = SMCCommand.readBytes.rawValue

    let readOutput = try callSMC(input: readParam)

    let bytes = withUnsafeBytes(of: readOutput.bytes) { rawBuffer in
      Array(rawBuffer.prefix(Int(dataSize)))
    }

    let preview = bytes.prefix(4).map { String(format: "0x%02x", $0) }.joined(separator: " ")
    log.debug(
      "smc.read key=\(key, privacy: .public) size=\(dataSize, privacy: .public) bytes=[\(preview, privacy: .public)]"
    )

    return (bytes, dataSize)
  }

  /// Write raw bytes using the size the SMC reports for the key.
  public func writeKey(_ key: String, bytes: [UInt8]) throws {
    let preview = bytes.prefix(4).map { String(format: "0x%02x", $0) }.joined(separator: " ")
    log.debug("smc.write key=\(key, privacy: .public) bytes=[\(preview, privacy: .public)]")

    let (param, output) = try fetchKeyInfo(key)

    var writeParam = param
    writeParam.data8 = SMCCommand.writeBytes.rawValue
    writeParam.keyInfo.dataSize = output.keyInfo.dataSize
    writeParam.bytes = bytesToTuple(bytes)

    let writeOutput = try callSMC(input: writeParam)

    if writeOutput.result != SMCResultCode.success.rawValue {
      guard let resultCode = SMCResultCode(rawValue: writeOutput.result) else {
        log.error("smc.write.failed key=\(key, privacy: .public) result=unknown")
        throw SMCError.firmware(.error)
      }
      log.error(
        "smc.write.failed key=\(key, privacy: .public) firmware=\(resultCode, privacy: .public)")
      throw SMCError.firmware(resultCode)
    }

    log.debug("smc.write.succeeded key=\(key, privacy: .public)")
  }

  /// List SMC keys by index. The result omits indices for which the IOKit call fails.
  public func enumerateKeys() -> [String] {
    guard let (countBytes, countSize) = try? readKey("#KEY"), countSize >= 4 else {
      log.error("smc.enumerate.failed reason=count-read-failed")
      return []
    }
    let totalKeys = SMCDataFormat.uint32(from: countBytes)
    log.debug("smc.enumerate.start total=\(totalKeys, privacy: .public)")

    var keys: [String] = []
    for index in 0..<totalKeys {
      var inp = SMCParamStruct()
      inp.data8 = SMCCommand.readIndex.rawValue
      inp.data32 = UInt32(index)
      guard let out = try? callSMC(input: inp) else {
        continue
      }
      let keyU32 = out.key
      let chars = [
        Character(UnicodeScalar(UInt8((keyU32 >> 24) & 0xFF))),
        Character(UnicodeScalar(UInt8((keyU32 >> 16) & 0xFF))),
        Character(UnicodeScalar(UInt8((keyU32 >> 8) & 0xFF))),
        Character(UnicodeScalar(UInt8(keyU32 & 0xFF))),
      ]
      keys.append(String(chars))
    }

    log.debug("smc.enumerate.done count=\(keys.count, privacy: .public)")
    return keys
  }

  /// Read the Mac model identifier from `hw.model`.
  public static func hardwareModel() -> String {
    var size = 0
    sysctlbyname("hw.model", nil, &size, nil, 0)
    var model = [CChar](repeating: 0, count: size)
    sysctlbyname("hw.model", &model, &size, nil, 0)
    return String(bytes: model.prefix { $0 != 0 }.map { UInt8($0) }, encoding: .utf8) ?? ""
  }

  // MARK: Public Helpers

  /// Read the key information and return both the request and response.
  public func fetchKeyInfo(
    _ key: String
  ) throws -> (param: SMCParamStruct, output: SMCParamStruct) {
    var param = SMCParamStruct()
    param.key = try fourCharCode(from: key)
    param.data8 = SMCCommand.readKeyInfo.rawValue
    let output = try callSMC(input: param)

    let dataType = withUnsafeBytes(of: output.keyInfo.dataType.bigEndian) { rawBuffer in
      String(bytes: rawBuffer, encoding: .ascii) ?? "????"
    }
    if output.result != SMCResultCode.success.rawValue {
      guard let resultCode = SMCResultCode(rawValue: output.result) else {
        log.error("smc.keyinfo.failed key=\(key, privacy: .public) result=unknown")
        throw SMCError.firmware(.error)
      }
      log.debug(
        "smc.keyinfo.result key=\(key, privacy: .public) result=\(resultCode, privacy: .public)")
      throw SMCError.firmware(resultCode)
    }

    log.debug(
      "smc.keyinfo key=\(key, privacy: .public) size=\(output.keyInfo.dataSize, privacy: .public) type=\(dataType, privacy: .public)"
    )
    return (param, output)
  }

  /// Send a request to AppleSMC. Inspect the firmware result in the response.
  public func callSMC(input: SMCParamStruct) throws -> SMCParamStruct {
    var inp = SMCParamStruct()
    withUnsafeMutableBytes(of: &inp) { rawBuffer in
      if let base = rawBuffer.baseAddress { memset(base, 0, rawBuffer.count) }
    }
    inp.key = input.key
    inp.data8 = input.data8
    // The `readIndex` command takes the requested key index in `data32`.
    inp.data32 = input.data32
    inp.keyInfo.dataSize = input.keyInfo.dataSize
    inp.bytes = input.bytes
    var out = SMCParamStruct()
    withUnsafeMutableBytes(of: &out) { rawBuffer in
      if let base = rawBuffer.baseAddress { memset(base, 0, rawBuffer.count) }
    }
    var outSize = MemoryLayout<SMCParamStruct>.stride

    let result = IOConnectCallStructMethod(
      connection,
      UInt32(SMCCommand.kernelIndex.rawValue),
      &inp,
      MemoryLayout<SMCParamStruct>.stride,
      &out,
      &outSize
    )

    guard result == kIOReturnSuccess else {
      log.error("smc.iokit.error result=\(String(result, radix: 16), privacy: .public)")
      throw SMCError.ioKit(result)
    }

    return out
  }

  /// Pack a four-character SMC key into a `UInt32` with the first byte most significant.
  public func fourCharCode(from string: String) throws -> UInt32 {
    guard string.count == 4 else {
      throw SMCError.firmware(.badParameter)
    }
    return string.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
  }

  /// The result contains 32 bytes. Short inputs receive zero padding and longer inputs contribute their first 32 bytes.
  public func bytesToTuple(_ array: [UInt8]) -> SMCParamStruct.Bytes32 {
    var padded = array + Array(repeating: 0, count: max(0, 32 - array.count))
    if padded.count > 32 { padded = Array(padded.prefix(32)) }

    return (
      padded[0], padded[1], padded[2], padded[3],
      padded[4], padded[5], padded[6], padded[7],
      padded[8], padded[9], padded[10], padded[11],
      padded[12], padded[13], padded[14], padded[15],
      padded[16], padded[17], padded[18], padded[19],
      padded[20], padded[21], padded[22], padded[23],
      padded[24], padded[25], padded[26], padded[27],
      padded[28], padded[29], padded[30], padded[31]
    )
  }
}
