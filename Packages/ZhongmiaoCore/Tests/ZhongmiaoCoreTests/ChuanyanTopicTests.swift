import Foundation
import Testing
@testable import ZhongmiaoCore

struct ChuanyanTopicTests {

    @Test func serviceIDRoundTrip() {
        let id = ChuanyanTopic.serviceID(for: "build-alerts")
        #expect(id == "chuanyan:build-alerts")
        #expect(ChuanyanTopic.topic(fromServiceID: id) == "build-alerts")
        #expect(ChuanyanTopic.isStandaloneServiceID(id))
    }

    @Test func legacyNtfyPrefixStillResolves() {
        #expect(ChuanyanTopic.topic(fromServiceID: "ntfy:ops") == "ops")
        #expect(ChuanyanTopic.isStandaloneServiceID("ntfy:ops"))
    }

    @Test func plainServiceIDsAreNotStandalone() {
        #expect(ChuanyanTopic.topic(fromServiceID: "shenshi") == nil)
        #expect(ChuanyanTopic.topic(fromServiceID: "chuanyan") == nil)
        #expect(!ChuanyanTopic.isStandaloneServiceID("shenshi"))
        #expect(ChuanyanTopic.topic(fromServiceID: "chuanyan:") == nil)
    }

    @Test func normalizesWhitespace() {
        #expect(ChuanyanTopic.normalized("  alerts \n") == "alerts")
        #expect(ChuanyanTopic.normalized("   ") == nil)
    }

    @Test func rejectsIllegalCharacters() {
        #expect(ChuanyanTopic.normalized("a/b") == nil)
        #expect(ChuanyanTopic.normalized("has space") == nil)
        #expect(ChuanyanTopic.normalized("中文主题") == nil)
        #expect(ChuanyanTopic.normalized("emoji🎉") == nil)
    }

    @Test func acceptsAllowedAlphabet() {
        #expect(ChuanyanTopic.normalized("Build_2026-10") == "Build_2026-10")
        #expect(ChuanyanTopic.normalized("-") == "-")
        #expect(ChuanyanTopic.normalized("_") == "_")
    }

    @Test func enforcesLength() {
        let longest = String(repeating: "a", count: ChuanyanTopic.maximumLength)
        #expect(ChuanyanTopic.isValid(longest))
        #expect(!ChuanyanTopic.isValid(longest + "a"))
    }

    @Test func validationMessages() {
        #expect(ChuanyanTopic.validationMessage(for: "") != nil)
        #expect(ChuanyanTopic.validationMessage(for: "a b") != nil)
        #expect(ChuanyanTopic.validationMessage(for: "alerts") == nil)
    }

    @Test func dedupeKeysDifferPerTopic() {
        let first = NotificationItem.makeID(
            serviceID: ChuanyanTopic.serviceID(for: "a"),
            eventID: "abc",
            title: "t",
            body: "b",
            createdAt: Date(timeIntervalSince1970: 0)
        )
        let second = NotificationItem.makeID(
            serviceID: ChuanyanTopic.serviceID(for: "b"),
            eventID: "abc",
            title: "t",
            body: "b",
            createdAt: Date(timeIntervalSince1970: 0)
        )
        #expect(first != second)
    }
}
