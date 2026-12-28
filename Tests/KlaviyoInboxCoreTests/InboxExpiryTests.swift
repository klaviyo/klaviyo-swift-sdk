//
//  InboxExpiryTests.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 12/10/26.
//

import Foundation
import KlaviyoInboxCore
import KlaviyoInboxTestSupport
#if canImport(Testing)
import Testing

/// `expiresAt` from the push's `expires_at`: an ISO 8601 string with an offset, stored as the instant it names.
@Suite
struct InboxExpiryTests {
    private let received = Date(timeIntervalSince1970: 1_800_000_000)
    /// 2026-12-24T14:59:11Z, the sample value from the ticket.
    private let sample = Date(timeIntervalSince1970: 1_798_124_351)

    /// Parses a minimal push with `expires_at` set to `json`, a raw JSON value, or left out when nil.
    private func parse(_ json: String?) -> InboxRecord? {
        let member = json.map { #""expires_at": \#($0)"# } ?? ""
        return InboxPayloadParser.parse(
            userInfo: InboxPayloadFixtures.userInfo(InboxPayloadFixtures.minimal(member)),
            receivedAt: received
        )
    }

    // MARK: Valid values

    @Test(arguments: [
        #""2026-12-24T14:59:11+00:00""#,
        #""2026-12-24T14:59:11Z""#,
        #""2026-12-24T09:59:11-05:00""#,
        #""2026-12-24T20:29:11+05:30""#
    ])
    func everyOffsetFormNamesTheSameInstant(json: String) throws {
        let record = try #require(parse(json))
        #expect(record.expiresAt == sample, Comment(rawValue: json))
    }

    @Test(arguments: [#""2026-12-24T14:59:11.500Z""#, #""2026-12-24T14:59:11.5+00:00""#, #""2026-12-24T09:59:11.500-05:00""#])
    func fractionalSecondsKeepTheFraction(json: String) throws {
        let record = try #require(parse(json))
        #expect(record.expiresAt == sample.addingTimeInterval(0.5), Comment(rawValue: json))
    }

    @Test
    func theSendTimePlaysNoPart() throws {
        let record = try #require(parse(#""2026-12-24T14:59:11+00:00""#))
        #expect(record.expiresAt == sample)
        #expect(record.expiresAt != record.sentAt)
    }

    @Test
    func aValueAlreadyInThePastIsStoredAsIs() throws {
        let record = try #require(parse(#""2020-01-01T00:00:00Z""#))
        let expiresAt = try #require(record.expiresAt)
        #expect(expiresAt < received)
        #expect(expiresAt == Date(timeIntervalSince1970: 1_577_836_800))
    }

    // MARK: Invalid values

    @Test
    func aPushWithNoKeyNeverExpires() throws {
        let record = try #require(parse(nil))
        #expect(record.expiresAt == nil)
    }

    /// Each of these stores no expiry and still captures the push, so the record exists and keeps its text.
    @Test(arguments: [
        "\"\"", #""   ""#, #""abc""#, #""soon""#,
        #""2026-12-24""#, #""2026-12-24T14:59:11""#, #""2026-12-24 14:59:11+00:00""#, #""14:59:11+00:00""#,
        "null", "true", "false", "1798124351", "[]", "{}"
    ])
    func anInvalidValueStoresNoExpiryAndStillCapturesThePush(json: String) throws {
        let record = try #require(parse(json), Comment(rawValue: json))
        #expect(record.expiresAt == nil, Comment(rawValue: json))
        #expect(record.title == "Title", "the push is captured as usual")
    }

    /// Recorded, not chosen: `InboxPayload.date`, the parser `_k.timestamp` uses, also reads a numeric string as
    /// epoch seconds (or milliseconds). `expires_at` shares it, so such a string is read as that instant. A JSON
    /// number or boolean is never read, because only a string is passed to the parser.
    @Test
    func aNumericStringIsReadAsEpochSecondsLikeTheTimestampParser() throws {
        let record = try #require(parse(#""1798124351""#))
        #expect(record.expiresAt == sample)
    }

    // MARK: Storage

    @Test
    func aPushThatArrivesAlreadyExpiredIsCapturedButNeverReturned() async throws {
        let record = try #require(parse(#""2020-01-01T00:00:00Z""#))
        let store = InboxStoreFixtures.store(appGroup: InboxStoreFixtures.temporaryAppGroup(), now: { received })
        let result = await store.capture(record, companyID: InboxPayloadFixtures.companyID)
        #expect(result == .captured)
        let message = try await store.message(id: InboxPayloadFixtures.transmissionID)
        #expect(message == nil)
    }

    @Test
    func expiresAtRoundTripsThroughTheStore() async throws {
        // Before `sample`, so neither message has expired when it is read back.
        let store = InboxStoreFixtures.store(
            appGroup: InboxStoreFixtures.temporaryAppGroup(),
            now: { Date(timeIntervalSince1970: 1_790_000_000) }
        )
        var withExpiry = InboxStoreFixtures.record(tm: "tm-1")
        withExpiry.expiresAt = sample
        let withoutExpiry = InboxStoreFixtures.record(tm: "tm-2")
        _ = await store.capture(withExpiry, companyID: InboxStoreFixtures.company)
        _ = await store.capture(withoutExpiry, companyID: InboxStoreFixtures.company)
        let first = try await store.message(id: "tm-1")
        let second = try await store.message(id: "tm-2")
        #expect(first?.expiresAt == sample)
        #expect(second?.expiresAt == nil)
    }
}

#endif
