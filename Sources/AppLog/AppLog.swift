//
//  AppLog.swift
//  AppLog
//
//  Created by Alexander Goodkind <alex@goodkind.io> on 2026-01-18.
//  Copyright © 2026, all rights reserved.
//

import CryptoKit
import Foundation
import Logging
import os

// MARK: - Privacy

/// Use `OSLogPrivacy` syntax to specify which interpolated values can appear in unified logs.
public struct AppLogPrivacy: Sendable {
  public static let `public` = AppLogPrivacy(.public)
  public static let `private` = AppLogPrivacy(.private)

  public static func `private`(mask _: Mask) -> AppLogPrivacy { AppLogPrivacy(.privateHash) }

  public struct Mask: Sendable {
    public static let hash = Mask()
  }

  private enum Kind { case `public`, `private`, privateHash }

  private let kind: Kind

  private init(_ kind: Kind) { self.kind = kind }

  func render(_ value: String) -> String {
    switch kind {
    case .public:
      return value
    case .private:
      return "<private>"
    case .privateHash:
      let digest = SHA256.hash(data: Data(value.utf8))
      let hex = digest.prefix(4).map { String(format: "%02x", $0) }.joined()
      return "<private:\(hex)>"
    }
  }
}

// MARK: - AppLogMessage

/// Every interpolated value requires an explicit `privacy` argument.
/// For example, `log.info("x=\(val)")` fails to compile.
public struct AppLogMessage: ExpressibleByStringInterpolation, ExpressibleByStringLiteral, Sendable
{
  public let rendered: String

  public init(stringLiteral value: String) {
    self.rendered = value
  }

  public init(stringInterpolation: StringInterpolation) {
    self.rendered = stringInterpolation.buffer
  }

  public struct StringInterpolation: StringInterpolationProtocol {
    var buffer = ""

    public init(literalCapacity: Int, interpolationCount: Int) {
      buffer.reserveCapacity(literalCapacity + interpolationCount * 8)
    }

    public mutating func appendLiteral(_ literal: String) {
      buffer += literal
    }

    public mutating func appendInterpolation(_ value: String, privacy: AppLogPrivacy) {
      buffer += privacy.render(value)
    }

    public mutating func appendInterpolation(_ value: Int, privacy: AppLogPrivacy) {
      buffer += privacy.render(String(value))
    }

    public mutating func appendInterpolation(_ value: UInt, privacy: AppLogPrivacy) {
      buffer += privacy.render(String(value))
    }

    public mutating func appendInterpolation(_ value: UInt32, privacy: AppLogPrivacy) {
      buffer += privacy.render(String(value))
    }

    public mutating func appendInterpolation(_ value: Double, privacy: AppLogPrivacy) {
      buffer += privacy.render(String(value))
    }

    public mutating func appendInterpolation(_ value: Float, privacy: AppLogPrivacy) {
      buffer += privacy.render(String(value))
    }

    public mutating func appendInterpolation(_ value: Bool, privacy: AppLogPrivacy) {
      buffer += privacy.render(value ? "true" : "false")
    }

    public mutating func appendInterpolation<T: CustomStringConvertible>(
      _ value: T, privacy: AppLogPrivacy
    ) {
      buffer += privacy.render(value.description)
    }
  }
}

// MARK: - AppLog namespace

public enum AppLog {
  nonisolated(unsafe) private static var _subsystem: String = "io.goodkind.fan"
  nonisolated(unsafe) private static var _bootstrapped: Bool = false
  private static let bootstrapLock = NSLock()

  /// Initialize logging at executable startup. `LoggingSystem.bootstrap` aborts on a second call.
  /// A lock ensures only one caller installs a Swift log handler.
  /// Each call sets a subsystem for new AppLog channels and logs process startup information.
  public static func bootstrap(subsystem: String) {
    bootstrapLock.lock()
    let firstCall = !_bootstrapped
    _bootstrapped = true
    bootstrapLock.unlock()

    _subsystem = subsystem
    if firstCall {
      LoggingSystem.bootstrap { label in
        OSLogHandler(subsystem: subsystem, category: label)
      }
    }
    let startLog = make(category: "AppLog")
    startLog.notice(
      "process.started subsystem=\(subsystem, privacy: .public) version=\(BuildInfo.version, privacy: .public) commit=\(BuildInfo.commit, privacy: .public) buildHash=\(BuildInfo.buildHash(), privacy: .public)"
    )
  }

  /// Create one channel at file scope per source file, such as `private let log = AppLog.make(category: "MyType")`.
  public static func make(category: String) -> Channel {
    Channel(logger: os.Logger(subsystem: _subsystem, category: category))
  }

  /// Use a signposter to measure operations that may exceed 50 ms.
  @available(macOS 12, *)
  public static func signposter(category: String = "Performance") -> OSSignposter {
    OSSignposter(subsystem: _subsystem, category: category)
  }

  // MARK: - Channel

  /// A separate channel avoids ambiguous string literals. Extending `os.Logger` with
  /// `AppLogMessage` overloads would let one literal match both `OSLogMessage` and `AppLogMessage`.
  /// Channel methods accept only `AppLogMessage` to enforce privacy annotations at compile time.
  public struct Channel: Sendable {
    private let logger: os.Logger

    init(logger: os.Logger) {
      self.logger = logger
    }

    public func debug(_ message: AppLogMessage) {
      logger.debug("\(message.rendered, privacy: .public)")
    }

    public func info(_ message: AppLogMessage) {
      logger.info("\(message.rendered, privacy: .public)")
    }

    public func notice(_ message: AppLogMessage) {
      logger.notice("\(message.rendered, privacy: .public)")
    }

    public func error(_ message: AppLogMessage) {
      logger.error("\(message.rendered, privacy: .public)")
    }

    public func fault(_ message: AppLogMessage) {
      logger.fault("\(message.rendered, privacy: .public)")
    }
  }
}

// MARK: - swift-log bridge

/// `AppLog.bootstrap` installs this handler for Swift `Logging` clients and their dependencies.
/// It writes their messages to Apple's unified log with `os.Logger`.
private struct OSLogHandler: LogHandler, Sendable {
  let logger: os.Logger
  var metadata: Logging.Logger.Metadata = [:]
  var logLevel: Logging.Logger.Level = .trace

  init(subsystem: String, category: String) {
    self.logger = os.Logger(subsystem: subsystem, category: category)
  }

  subscript(metadataKey key: String) -> Logging.Logger.Metadata.Value? {
    get { metadata[key] }
    set { metadata[key] = newValue }
  }

  func log(event: LogEvent) {
    let type: OSLogType =
      switch event.level {
      case .trace, .debug: .debug
      case .info, .notice: .info
      case .warning, .error: .error
      case .critical: .fault
      }
    var merged = metadata
    if let eventMetadata = event.metadata {
      merged.merge(eventMetadata) { _, new in new }
    }
    let suffix = merged.isEmpty ? "" : " meta=\(merged.description)"
    logger.log(
      level: type,
      "\(event.message.description, privacy: .public)\(suffix, privacy: .public)"
    )
  }
}
