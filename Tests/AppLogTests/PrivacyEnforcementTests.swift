//
//  PrivacyEnforcementTests.swift
//  AppLogTests
//
//  Created by Alexander Goodkind <alex@goodkind.io> on 2026-01-18.
//  Copyright © 2026, all rights reserved.
//

import AppLog
import Testing

#if false
  // [check-privacy-enforcement.sh](../../Scripts/check-privacy-enforcement.sh) enables this
  // block and runs `swift build`. Interpolation without a privacy argument must fail to compile.
  func shouldNotCompile() {
    let log = AppLog.make(category: "Test")
    let name = "alice"
    log.info("session.created name=\(name)")
  }
#endif

@Suite("AppLog")
struct PrivacyEnforcementTests {
  @Test("bootstrap is idempotent")
  func bootstrapIdempotent() {
    AppLog.bootstrap(subsystem: "io.goodkind.fan.test")
    AppLog.bootstrap(subsystem: "io.goodkind.fan.test")
  }

  @Test("make returns a usable channel")
  func makeChannel() {
    AppLog.bootstrap(subsystem: "io.goodkind.fan.test")
    let log = AppLog.make(category: "Test")
    log.info("test.event value=\("hello", privacy: .public)")
    log.debug("test.debug count=\(42, privacy: .public)")
    log.notice("test.notice")
    log.error("test.error")
  }

  @Test("privacy public renders plaintext")
  func privacyPublicRendersPlaintext() {
    let msg: AppLogMessage = "x=\("hello", privacy: .public)"
    #expect(msg.rendered == "x=hello")
  }

  @Test("privacy private renders redacted")
  func privacyPrivateRendersRedacted() {
    let msg: AppLogMessage = "x=\("secret", privacy: .private)"
    #expect(msg.rendered == "x=<private>")
  }

  @Test("privacy privateHash renders stable hash prefix")
  func privacyHashRendersHash() {
    let msg1: AppLogMessage = "x=\("alice", privacy: .private(mask: .hash))"
    let msg2: AppLogMessage = "x=\("alice", privacy: .private(mask: .hash))"
    #expect(msg1.rendered == msg2.rendered)
    #expect(msg1.rendered.hasPrefix("x=<private:"))
  }
}
