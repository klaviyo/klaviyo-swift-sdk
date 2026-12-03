//
//  InboxMessageMappingTests.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 11/4/26.
//

@testable import KlaviyoInbox
import Foundation
import KlaviyoInboxCore
import KlaviyoInboxTestSupport
#if canImport(Testing)
import Testing

@Suite
struct InboxMessageMappingTests {
    private let base = InboxStoreFixtures.baseDate

    private func stored(
        _ messageID: String = "tm-1",
        isRead: Bool = false,
        isArchived: Bool = false
    ) -> StoredInboxMessage {
        let createdAt = base.addingTimeInterval(1)
        let receivedAt = base.addingTimeInterval(5)
        let envelope = InboxStoreFixtures.envelope(id: messageID, createdAt: createdAt)
        return StoredInboxMessage(
            id: messageID,
            companyID: InboxStoreFixtures.company,
            payload: InboxStoredPayload(
                envelope: envelope,
                attribution: Data(#"{"tm":"\#(messageID)","pt":"device-token"}"#.utf8)
            ),
            state: InboxEnvelope.State(
                readAt: isRead ? base : nil,
                dismissedAt: isArchived ? base : nil
            ),
            receivedAt: receivedAt
        )
    }

    @Test
    func theDestinationTypesAreTheStablePushActionTypes() {
        #expect(InboxDestinationType.openApp.rawValue == "open_app")
        #expect(InboxDestinationType.deepLink.rawValue == "deep_link")
        #expect(InboxDestinationType.openUrl.rawValue == "open_url")
    }

    @Test
    func everyEnumLikeNameIsTheSchemaValue() {
        #expect(InboxChannel.push.rawValue == "push")
        #expect(InboxChannel.email.rawValue == "email")
        #expect(InboxChannel.sms.rawValue == "sms")
        #expect(InboxChannel.rcs.rawValue == "rcs")
        #expect(InboxChannel.whatsapp.rawValue == "whatsapp")
        #expect(InboxChannel.inApp.rawValue == "in_app")
        #expect(InboxChannel.api.rawValue == "api")
        #expect(InboxChannel.manual.rawValue == "manual")
        #expect(InboxChannel.native.rawValue == "native")
        #expect(InboxSourceMode.native.rawValue == "native")
        #expect(InboxSourceMode.derived.rawValue == "derived")
        #expect(InboxSourceMode.linked.rawValue == "linked")
        #expect(InboxClassificationType.promotional.rawValue == "promotional")
        #expect(InboxClassificationType.transactional.rawValue == "transactional")
        #expect(InboxClassificationType.account.rawValue == "account")
        #expect(InboxClassificationType.system.rawValue == "system")
        #expect(InboxContentFormat.blocks.rawValue == "blocks")
        #expect(InboxContentFormat.htmlHosted.rawValue == "html_hosted")
        #expect(InboxContentFormat.linkOut.rawValue == "link_out")
        #expect(InboxTemplate.card.rawValue == "card")
        #expect(InboxTemplate.listItem.rawValue == "list_item")
        #expect(InboxTemplate.banner.rawValue == "banner")
        #expect(InboxConsentBasis.inboxOptIn.rawValue == "inbox_optin")
        #expect(InboxConsentBasis.sourceChannelConsent.rawValue == "source_channel_consent")
        #expect(InboxConsentBasis.transactional.rawValue == "transactional")
    }

    @Test
    func theEnvelopeMapsFieldForField() {
        let message = InboxMessage(stored())
        #expect(message.id == "tm-1")
        #expect(message.createdAt == base.addingTimeInterval(1))
        #expect(message.source.channel == .push)
        #expect(message.source.mode == .derived)
        #expect(message.classification.type == .promotional)
        #expect(message.classification.topic == "sale")
        #expect(message.classification.priority == 3)
        #expect(message.classification.extras == ["k1": "v1"])
        #expect(message.content.title == "Sale")
        #expect(message.content.preview == "50% off")
        #expect(message.content.imageURL == URL(string: "https://example.com/i.png"))
        #expect(message.content.format == .blocks)
        #expect(message.presentation.template == .card)
        #expect(message.consent.basis == .sourceChannelConsent)
        #expect(message.receivedAt == base.addingTimeInterval(5))
    }

    @Test
    func theTextAndButtonBlocksMapWithTheirActions() {
        let message = InboxMessage(stored())
        #expect(message.content.blocks.first == .text("50% off"))
        let buttons = message.actionButtons
        #expect(buttons.map(\.id) == ["a1", "a2"])
        #expect(buttons.map(\.label) == ["Shop", "Web"])
        #expect(buttons.map(\.action.type) == [.deepLink, .openUrl])
        #expect(buttons[0].action.url == URL(string: "myapp://sale"))
    }

    @Test
    func theDefaultActionMapsFromTheEnvelope() {
        let message = InboxMessage(stored())
        #expect(message.defaultAction.type == .deepLink)
        #expect(message.defaultAction.url == URL(string: "myapp://home"))
        #expect(message.actionButtons.map(\.id) == ["a1", "a2"])
    }

    @Test
    func anUnknownBlockTypeSurvivesIntoThePublicModel() {
        var stored = stored()
        stored.payload.envelope.content.blocks = [.unknown(type: "carousel", json: Data(#"{"type":"carousel"}"#.utf8))]
        guard case let .unknown(type, json) = InboxMessage(stored).content.blocks.first else {
            Issue.record("the unknown block should survive")
            return
        }
        #expect(type == "carousel")
        #expect(json == Data(#"{"type":"carousel"}"#.utf8))
    }

    @Test
    func anUnknownChannelSurvivesIntoThePublicModel() {
        var stored = stored()
        stored.payload.envelope.source.channel = "carrier_pigeon"
        let message = InboxMessage(stored)
        #expect(message.source.channel.rawValue == "carrier_pigeon")
        #expect(message.source.channel != .push)
    }

    @Test
    func readAndArchivedComeFromTheStateTimestamps() {
        let readOnly = InboxMessage(stored(isRead: true, isArchived: false))
        let archivedOnly = InboxMessage(stored(isRead: false, isArchived: true))
        #expect(readOnly.isRead)
        #expect(!readOnly.isArchived)
        #expect(!archivedOnly.isRead)
        #expect(archivedOnly.isArchived)
        #expect(readOnly.state.readAt == base)
        #expect(archivedOnly.state.dismissedAt == base)
    }

    @Test
    func theAttributionIsAvailableToClickEventsButNotPublic() throws {
        let message = InboxMessage(stored())
        let data = try #require(message.attributionJSON)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["tm"] as? String == "tm-1")
    }

    @Test
    func theOpaqueIDIsStableForTheSameMessage() {
        #expect(InboxMessage(stored("tm-9")).id == InboxMessage(stored("tm-9")).id)
        #expect(InboxMessage(stored("tm-9")).id != InboxMessage(stored("tm-8")).id)
    }
}

#endif
