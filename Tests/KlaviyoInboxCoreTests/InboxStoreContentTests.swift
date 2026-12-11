//
//  InboxStoreContentTests.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 12/10/26.
//

@testable import KlaviyoInboxCore
import CoreData
import Foundation
import KlaviyoInboxTestSupport
#if canImport(Testing)
import Testing

/// The envelope columns and the typed content blob.
@Suite
struct InboxStoreContentTests {
    private let appGroup = InboxStoreFixtures.temporaryAppGroup()
    private let company = InboxStoreFixtures.company

    private func makeStore() -> InboxStore {
        InboxStoreFixtures.store(appGroup: appGroup)
    }

    /// Reads a column straight from SQLite, the way another process would.
    private func scalar(_ column: String, id: String) -> String? {
        do {
            return try InboxStoreFixtures.query(
                "SELECT \(column) FROM ZINBOXMESSAGE WHERE ZTRANSMISSIONID = '\(id)';",
                in: appGroup
            )
        } catch {
            Issue.record("query failed: \(error)")
            return nil
        }
    }

    // MARK: Per-field columns

    @Test
    func everyEnvelopeFieldIsItsOwnColumnAndRoundTrips() async throws {
        let store = makeStore()
        let record = InboxStoreFixtures.record(tm: "tm-1", sentAt: Date(timeIntervalSince1970: 1_799_999_000))
        let result = await store.capture(record, companyID: company)
        #expect(result == .captured)

        #expect(scalar("ZTYPE", id: "tm-1") == "push")
        #expect(scalar("ZTITLE", id: "tm-1") == "Sale")
        #expect(scalar("ZBODY", id: "tm-1") == "50% off")
        #expect(scalar("ZTHUMBNAILURL", id: "tm-1") == "https://example.com/i.png")
        #expect(scalar("ZDELIVERY", id: "tm-1") == "captured")
        #expect(scalar("ZCOMPANYID", id: "tm-1") == company)

        let message = try await store.message(id: "tm-1")

        let stored = try #require(message)
        #expect(stored.record == record)
        #expect(stored.delivery == "captured")
        #expect(stored.sentAt == Date(timeIntervalSince1970: 1_799_999_000))
        #expect(stored.record.attribution.properties == record.attribution.properties)
        #expect(stored.record.attribution.rawProperties == record.attribution.rawProperties)
    }

    @Test
    func nilTitleBodyAndThumbnailRoundTripAsNil() async throws {
        var record = InboxStoreFixtures.record(tm: "tm-1")
        record.title = nil
        record.body = nil
        record.thumbnailURL = nil
        _ = await makeStore().capture(record, companyID: company)
        let message = try await makeStore().message(id: "tm-1")
        let stored = try #require(message)
        #expect(stored.record.title == nil)
        #expect(stored.record.body == nil)
        #expect(stored.record.thumbnailURL == nil)
    }

    @Test
    func theModelHasNoReceivedAtSearchTextOrTransportColumns() {
        let names = Set(InboxStoreModel.current.entitiesByName[InboxStoreModel.entityName]?.propertiesByName.keys ?? [:].keys)
        for dropped in ["receivedAt", "searchText", "payload", "mutableContent", "contentAvailable", "priority", "sound"] {
            #expect(!names.contains(dropped), Comment(rawValue: dropped))
        }
        for kept in ["type", "title", "body", "thumbnailURL", "defaultDestination", "sentAt", "delivery",
                     "isRead", "isArchived", "attribution", "metadata", "content", "companyID",
                     "transmissionID", "updatedAt", "expiresAt"] {
            #expect(names.contains(kept), Comment(rawValue: kept))
        }
    }

    // MARK: Type and content

    @Test
    func anUnknownTypeKeepsItsRawTypeAndJSONAndTheEnvelope() async throws {
        let store = makeStore()
        let record = InboxStoreFixtures.unknownRecord(tm: "tm-1", type: "Coupon-V2", json: #"{ "code" : "SAVE10" }"#)
        let result = await store.capture(record, companyID: company)
        #expect(result == .captured)
        #expect(scalar("ZTYPE", id: "tm-1") == "Coupon-V2", "the raw string, not a normalized one")

        let message = try await store.message(id: "tm-1")

        let stored = try #require(message)
        #expect(stored.record.content == .unknown(type: "Coupon-V2", json: Data(#"{ "code" : "SAVE10" }"#.utf8)))
        #expect(stored.record.title == "Sale")
        #expect(stored.record.defaultDestination == record.defaultDestination)
        #expect(stored.sentAt == record.sentAt)
    }

    @Test
    func aCorruptedPushBlobReturnsDefaultsKeepsTheTypeAndNeverHidesTheRow() async throws {
        let store = makeStore()
        var record = InboxStoreFixtures.record(tm: "tm-1", sentAt: Date(timeIntervalSince1970: 1_799_999_000))
        record.title = "List title"
        record.body = "List body"
        _ = await store.capture(record, companyID: company)
        try InboxStoreFixtures.execute("UPDATE ZINBOXMESSAGE SET ZCONTENT = X'00' WHERE ZTRANSMISSIONID = 'tm-1';", in: appGroup)

        let message = try await store.message(id: "tm-1")

        let stored = try #require(message)
        let expected = InboxPushContent(
            title: "List title",
            body: "List body",
            receivedAt: Date(timeIntervalSince1970: 1_799_999_000)
        )
        #expect(stored.record.content == .push(expected))
        #expect(scalar("ZTYPE", id: "tm-1") == "push", "the type column is left unchanged")

        let page = try await store.page(companyID: company, limit: 10, after: nil)
        #expect(page.messages.map(\.id) == ["tm-1"], "the row is still listed")
    }

    @Test
    func aMissingContentBlobForAKnownTypeStillReadsAsThatType() async throws {
        let store = makeStore()
        _ = await store.capture(InboxStoreFixtures.record(tm: "tm-1"), companyID: company)
        try InboxStoreFixtures.execute("UPDATE ZINBOXMESSAGE SET ZCONTENT = X'' WHERE ZTRANSMISSIONID = 'tm-1';", in: appGroup)
        let message = try await store.message(id: "tm-1")
        let stored = try #require(message)
        guard case .push = stored.record.content else {
            Issue.record("a known type stays that type")
            return
        }
    }

    // MARK: Identity and retention

    @Test
    func theMessageIDIsUniqueAcrossTheWholeStore() async {
        let store = makeStore()
        let first = await store.capture(InboxStoreFixtures.record(tm: "tm-1"), companyID: company)
        let sameIDOtherType = await store.capture(InboxStoreFixtures.unknownRecord(tm: "tm-1"), companyID: company)
        let sameIDOtherCompany = await store.capture(InboxStoreFixtures.record(tm: "tm-1"), companyID: "Other1")
        #expect(first == .captured)
        #expect(sameIDOtherType == .duplicate)
        #expect(sameIDOtherCompany == .duplicate)
    }

    @Test
    func retentionStillKeepsTheNewestHundredPerCompanyAcrossTypes() async throws {
        let store = makeStore()
        for index in 0..<105 {
            var record = index.isMultiple(of: 2)
                ? InboxStoreFixtures.record(tm: "tm-\(index)")
                : InboxStoreFixtures.unknownRecord(tm: "tm-\(index)")
            record.sentAt = InboxStoreFixtures.baseDate.addingTimeInterval(TimeInterval(index))
            _ = await store.capture(record, companyID: company)
        }
        let count = try InboxStoreFixtures.query("SELECT COUNT(*) FROM ZINBOXMESSAGE;", in: appGroup)
        #expect(count == "100")
        let messagetm0 = try await store.message(id: "tm-0")
        #expect(messagetm0 == nil)
        let messagetm104 = try await store.message(id: "tm-104")
        #expect(messagetm104 != nil)
    }
}

#endif
