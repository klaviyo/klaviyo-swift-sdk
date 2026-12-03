//
//  InboxServerParserTests.swift
//  KlaviyoInboxTests
//

@testable import KlaviyoInbox
import Foundation
import KlaviyoFoundation
#if canImport(Testing)
import Testing

struct InboxServerParserTests {
    private func parse(_ json: String) -> InboxServerPage? {
        InboxServerParser.parsePage(Data(json.utf8))
    }

    @Test
    func parsesAMessageWithNullContent() throws {
        let page = try #require(parse(Fixture.page(items: Fixture.item())))
        let message = try #require(page.messages.first)
        #expect(message.transmissionID == "01TM")
        #expect(message.isRead == false)
        #expect(message.contentJSON == nil)
        #expect(message.sentAt != nil)
        #expect(message.readUpdatedAt == nil)
        #expect(message.updatedAt == nil)
        #expect(page.nextCursor == nil)
    }

    @Test
    func contentObjectBecomesSortedKeyJSON() throws {
        let page = try #require(parse(Fixture.page(items: Fixture.item(content: "{\"title\":\"T\",\"body\":\"B\"}"))))
        #expect(page.messages.first?.contentJSON == "{\"body\":\"B\",\"title\":\"T\"}")
    }

    @Test
    func nonObjectContentFailsThePage() {
        #expect(parse(Fixture.page(items: Fixture.item(content: "\"text\""))) == nil)
        #expect(parse(Fixture.page(items: Fixture.item(content: "[1]"))) == nil)
    }

    @Test
    func unknownFieldsAreIgnoredAndUpdatedAtIsParsed() throws {
        let extra = ",\"future_field\":1,\"updated_at\":\"2026-10-15T12:06:00+00:00\""
        let page = try #require(parse(Fixture.page(items: Fixture.item(extra: extra))))
        #expect(page.messages.first?.updatedAt != nil)
    }

    @Test
    func presentButBadTimestampFailsThePage() {
        #expect(parse(Fixture.page(items: Fixture.item(extra: ",\"updated_at\":\"yesterday\""))) == nil)
        #expect(parse(Fixture.page(items: Fixture.item(extra: ",\"updated_at\":5"))) == nil)
    }

    @Test
    func oneMalformedItemFailsTheWholePage() {
        let good = Fixture.item(id: "A")
        let bad = Fixture.item(id: " ")
        #expect(parse(Fixture.page(items: "\(good),\(bad)")) == nil)
        #expect(parse(Fixture.page(items: "\(good),5")) == nil)
    }

    @Test
    func booleansMustBeBooleans() {
        #expect(parse(Fixture.page(items: Fixture.item(isRead: "1"))) == nil)
        #expect(parse(Fixture.page(items: Fixture.item(isRead: "\"true\""))) == nil)
    }

    @Test
    func badEnvelopeFails() {
        #expect(parse("not json") == nil)
        #expect(parse("{\"data\":{}}") == nil)
        #expect(parse("[]") == nil)
    }

    @Test
    func emptyPageWithNextCursorIsNormal() throws {
        let link = "https://a.klaviyo.com/api/inbox-messages?page%5Bcursor%5D=abc"
        let page = try #require(parse(Fixture.page(next: link)))
        #expect(page.messages.isEmpty)
        #expect(page.nextCursor == "abc")
    }

    @Test
    func cursorKeepsItsEncodedBytes() throws {
        let link = "https://a.klaviyo.com/api/inbox-messages?profile_id=p&page%5Bcursor%5D=ab%2Bc%3D%3D&page%5Bsize%5D=5"
        let actual18 = try #require(parse(Fixture.page(next: link))).nextCursor
        #expect(actual18 == "ab%2Bc%3D%3D")
        let bracket = "https://a.klaviyo.com/x?page[cursor]=ab%2Bc"
        let actual19 = try #require(parse(Fixture.page(next: bracket))).nextCursor
        #expect(actual19 == "ab%2Bc")
        let withFragment = "https://a.klaviyo.com/x?page%5Bcursor%5D=q%3D#frag"
        let actual20 = try #require(parse(Fixture.page(next: withFragment))).nextCursor
        #expect(actual20 == "q%3D")
    }

    @Test
    func nextLinkWithoutACursorFailsThePage() {
        #expect(parse(Fixture.page(next: "https://a.klaviyo.com/x?page%5Bsize%5D=5")) == nil)
        #expect(parse(Fixture.page(next: "https://a.klaviyo.com/x?page%5Bcursor%5D=")) == nil)
        #expect(parse(Fixture.page(next: "https://a.klaviyo.com/x?page%5Bcursor%5D=a%zzb")) == nil)
        #expect(parse(Fixture.page(next: "https://a.klaviyo.com/x?page%5Bcursor%5D=a b")) == nil)
        #expect(parse(Fixture.page(next: "no-query-here")) == nil)
    }

    @Test
    func acceptedCountMustBeAWholeNonBooleanNumber() {
        func count(_ value: String) -> Int? {
            InboxServerParser.parseAcceptedCount(Data("{\"data\":{\"attributes\":{\"accepted_count\":\(value)}}}".utf8))
        }
        #expect(count("3") == 3)
        #expect(count("3.0") == 3)
        #expect(count("1.5") == nil)
        #expect(count("true") == nil)
        #expect(count("\"3\"") == nil)
        #expect(InboxServerParser.parseAcceptedCount(Data("{}".utf8)) == nil)
    }

    @Test
    func structuredErrorNeedsANonEmptyErrorsArray() {
        let json = "{\"errors\":[{\"status\":403,\"detail\":\"Invalid scope\"}]}"
        let structured = InboxServerParser.errorBody(Data(json.utf8))
        #expect(structured.isStructured)
        #expect(structured.detail == "Invalid scope")
        #expect(!InboxServerParser.errorBody(Data("{\"errors\":[]}".utf8)).isStructured)
        #expect(!InboxServerParser.errorBody(Data("<html>blocked</html>".utf8)).isStructured)
    }

    @Test
    func changedAtIsUTCMillisecondsWithLiteralOffset() {
        let date = Date(timeIntervalSince1970: 1_760_529_900.123)
        #expect(InboxServerTime.changedAt(date) == "2025-10-15T12:05:00.123+00:00")
    }

    @Test
    func changedAtIgnoresTheDeviceTimeZone() {
        let date = Date(timeIntervalSince1970: 1_760_529_900.5)
        let original = NSTimeZone.default
        defer { NSTimeZone.default = original }
        NSTimeZone.default = TimeZone(identifier: "Asia/Kolkata") ?? original
        #expect(InboxServerTime.changedAt(date) == "2025-10-15T12:05:00.500+00:00")
    }

    @Test
    func changedAtRoundTripsThroughTheISOParser() throws {
        let date = Date(timeIntervalSince1970: 1_760_529_900.123)
        let parsed = try #require(Date(iso8601: InboxServerTime.changedAt(date)))
        #expect(abs(parsed.timeIntervalSince(date)) < 0.001)
    }

    @Test
    func aPresentButWrongTypeLinksFailsThePage() {
        #expect(parse("{\"data\":[],\"links\":[]}") == nil)
        #expect(parse("{\"data\":[],\"links\":\"x\"}") == nil)
        #expect(parse("{\"data\":[],\"links\":null}") != nil)
        #expect(parse("{\"data\":[]}") != nil)
    }

    @Test
    func cursorParameterNameMatchesWhateverTheHexCase() throws {
        let link = "https://a.klaviyo.com/x?page%5bcursor%5D=abc"
        let page = try #require(parse(Fixture.page(next: link)))
        #expect(page.nextCursor == "abc")
    }

    @Test
    func timestampsWithMicrosecondsAndZParse() throws {
        for stamp in ["2026-10-15T12:00:00.123456+00:00", "2026-10-15T12:00:00.123+00:00", "2026-10-15T12:00:00Z"] {
            let item = Fixture.item(extra: ",\"updated_at\":\"\(stamp)\"")
            let page = try #require(parse(Fixture.page(items: item)), "\(stamp)")
            #expect(page.messages.first?.updatedAt != nil, "\(stamp)")
        }
    }
}
#endif
