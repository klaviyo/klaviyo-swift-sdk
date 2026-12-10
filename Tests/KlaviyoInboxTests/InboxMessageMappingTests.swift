//
//  InboxMessageMappingTests.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 11/4/26.
//

@testable import KlaviyoInbox
import Foundation
import KlaviyoFoundation
import KlaviyoInboxCore
import KlaviyoInboxTestSupport
#if canImport(Testing)
import Testing

@Suite
struct InboxMessageMappingTests {
    private let base = InboxStoreFixtures.baseDate

    private func stored(
        _ tm: String = "tm-1",
        isRead: Bool = false,
        isArchived: Bool = false,
        record customRecord: InboxRecord? = nil,
        delivery: String = InboxDelivery.captured
    ) -> StoredInboxMessage {
        let sent = base.addingTimeInterval(1)
        let received = base.addingTimeInterval(5)
        let record = customRecord ?? InboxStoreFixtures.record(tm: tm, sentAt: sent, receivedAt: received)
        return StoredInboxMessage(
            id: tm,
            record: record,
            isRead: isRead,
            isArchived: isArchived,
            delivery: delivery
        )
    }

    private func push(_ message: InboxMessage) -> PushContent {
        guard case let .push(push) = message.content else {
            Issue.record("expected push content")
            return PushContent(
                title: nil, body: nil, media: nil, actions: [], customData: [:], badge: nil, receivedAt: .distantPast
            )
        }
        return push
    }

    /// The raw values are what hosts compare against, so they are pinned here, and every push action type
    /// has to have a public counterpart.
    @Test
    func theDestinationTypesAreTheStablePushActionTypes() {
        #expect(InboxDestinationType.openApp.rawValue == "open_app")
        #expect(InboxDestinationType.deepLink.rawValue == "deep_link")
        #expect(InboxDestinationType.openUrl.rawValue == "open_url")
        let publicValues: Set<String> = [
            InboxDestinationType.openApp.rawValue,
            InboxDestinationType.deepLink.rawValue,
            InboxDestinationType.openUrl.rawValue
        ]
        for action in [ActionType.openApp, .deepLink, .openUrl] {
            #expect(publicValues.contains(action.rawValue))
        }
    }

    @Test
    func theStoredAttributionCarriesOver() throws {
        let message = InboxMessage(stored())
        let data = try #require(message.attributionJSON)
        let json = try JSONSerialization.jsonObject(with: data)
        let object = try #require(json as? [String: Any])
        #expect(object["tm"] as? String == "tm-1")
        #expect(object["pt"] == nil)
        #expect(message.attribution == ["tm": "tm-1", "c": InboxStoreFixtures.company, "$flow": "F1"])
    }

    @Test
    func envelopeFieldsCarryOver() {
        let message = InboxMessage(stored())
        #expect(message.id == "tm-1")
        #expect(message.title == "Sale")
        #expect(message.body == "50% off")
        #expect(message.thumbnailURL == URL(string: "https://example.com/i.png"))
        #expect(message.type == .push)
    }

    @Test
    func pushContentFieldsCarryOver() throws {
        let push = push(InboxMessage(stored()))
        #expect(push.title == "Sale (full)")
        #expect(push.body == "50% off everything (full)")
        #expect(push.media?.url == URL(string: "https://example.com/i.png"))
        #expect(push.media?.type == "png")
        #expect(push.customData == ["k1": "v1"])
    }

    @Test
    func timestampsCarryOver() throws {
        let message = InboxMessage(stored())
        #expect(message.sentAt == base.addingTimeInterval(1))
        #expect(push(message).receivedAt == base.addingTimeInterval(5))
    }

    @Test
    func theDefaultDestinationAndEachActionKeepTheirTypeAndURL() throws {
        let message = InboxMessage(stored())
        let actions = push(message).actions
        #expect(message.defaultDestination.type == .deepLink)
        #expect(message.defaultDestination.url == URL(string: "myapp://home"))
        #expect(actions.map(\.id) == ["a1", "a2"])
        #expect(actions.map(\.label) == ["Shop", "Web"])
        #expect(actions.map(\.destination.type) == [.deepLink, .openUrl])
        #expect(actions[1].destination.url == URL(string: "https://example.com"))
    }

    @Test
    func anOpenAppDestinationHasNoURL() {
        var record = InboxStoreFixtures.record(tm: "tm-1")
        record.defaultDestination = .openApp
        let message = InboxMessage(stored(record: record))
        #expect(message.defaultDestination.type == .openApp)
        #expect(message.defaultDestination.url == nil)
    }

    @Test
    func allFourBadgeValuesCarryOver() throws {
        let badge = push(InboxMessage(stored())).badge
        #expect(badge?.apsBadge == 3)
        #expect(badge?.config == "set_count")
        #expect(badge?.value == 5)
        #expect(badge?.notificationCount == 7)
    }

    @Test
    func aPushWithNoBadgeHasNoBadge() throws {
        var record = InboxStoreFixtures.record(tm: "tm-1")
        guard case var .push(content) = record.content else { return }
        content.badge = nil
        record.content = .push(content)
        #expect(push(InboxMessage(stored(record: record))).badge == nil)
    }

    @Test
    func readAndArchivedStateCarryOverIndependently() {
        let readOnly = InboxMessage(stored(isRead: true, isArchived: false))
        let archivedOnly = InboxMessage(stored(isRead: false, isArchived: true))
        #expect(readOnly.state == InboxMessageState(isRead: true, isArchived: false))
        #expect(archivedOnly.state == InboxMessageState(isRead: false, isArchived: true))
    }

    @Test
    func updatedAtAndExpiresAtCarryOverButAreNotPublic() {
        let updated = base.addingTimeInterval(9)
        let expires = base.addingTimeInterval(99)
        var stored = stored(isRead: true)
        stored.updatedAt = updated
        stored.expiresAt = expires
        let message = InboxMessage(stored)
        #expect(message.state.updatedAt == updated)
        #expect(message.expiresAt == expires)
        #expect(InboxMessage(self.stored()).state.updatedAt == nil)
        #expect(InboxMessage(self.stored()).expiresAt == nil)
    }

    @Test
    func statesWithTheSameFlagsButADifferentUpdatedAtAreNotEqual() {
        let first = InboxMessageState(isRead: true, isArchived: false, updatedAt: base)
        let second = InboxMessageState(isRead: true, isArchived: false, updatedAt: base.addingTimeInterval(1))
        #expect(first != second)
        #expect(first.isRead == second.isRead && first.isArchived == second.isArchived)
    }

    @Test
    func aCapturedMessageHasTheCapturedDelivery() {
        #expect(InboxMessage(stored()).delivery == .captured)
    }

    @Test
    func theDeliveryKeepsAnyStoredRawValue() {
        #expect(InboxMessage(stored(delivery: "server")).delivery == .server)
        #expect(InboxMessage(stored(delivery: "later")).delivery.rawValue == "later")
    }

    @Test
    func aTypeWithNoCaseMapsToUnknownWithItsRawTypeAndJSON() {
        let record = InboxStoreFixtures.unknownRecord(tm: "tm-1", type: "coupon", json: #"{"code":"SAVE10"}"#)
        let message = InboxMessage(stored(record: record))
        #expect(message.type == .unknown)
        #expect(message.content == .unknown(type: "coupon", json: Data(#"{"code":"SAVE10"}"#.utf8)))
        #expect(message.title == "Sale", "the envelope is intact")
        #expect(message.sentAt == base)
    }

    @Test
    func theTypeIsDerivedFromTheContent() {
        #expect(InboxMessage(stored()).type == InboxMessage(stored()).content.type)
        #expect(InboxContent.unknown(type: "x", json: Data()).type == .unknown)
    }

    @Test
    func theOpaqueIDIsStableForTheSameMessage() {
        #expect(InboxMessage(stored("tm-9")).id == InboxMessage(stored("tm-9")).id)
        #expect(InboxMessage(stored("tm-9")).id != InboxMessage(stored("tm-8")).id)
    }
}

#endif
