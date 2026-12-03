//
//  InboxRecordTests.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 10/8/26.
//

import Foundation
import KlaviyoInboxCore
#if canImport(Testing)
import Testing

@Suite
struct InboxRecordTests {
    @Test
    func storedPayloadSurvivesAJSONRoundTrip() throws {
        let stored = InboxStoredPayload(
            envelope: InboxEnvelope(
                id: "tm-1",
                createdAt: Date(timeIntervalSince1970: 100),
                source: InboxEnvelope.Source(
                    channel: "push",
                    mode: "derived",
                    flowID: "F1",
                    dedupeKey: "tm-1"
                ),
                content: InboxEnvelope.Content(
                    title: "Title",
                    preview: "Preview",
                    imageURL: URL(string: "https://example.com/i.png"),
                    blocks: [
                        .text("Body"),
                        .button(id: "a", label: "A", action: InboxEnvelope.Action(type: "deep_link", url: "myapp://a"))
                    ],
                    actions: [InboxEnvelope.Action(type: "open_app")]
                )
            ),
            attribution: Data(#"{"tm":"tm-1"}"#.utf8),
            extras: InboxPushExtras(
                badge: InboxBadge(apsBadge: 1, config: "set_count", value: 2, notificationCount: 3),
                transport: InboxTransportFlags(mutableContent: true, priority: "10"),
                collapseID: "c1"
            )
        )
        let decoded = try InboxStoredPayload.decoded(from: stored.encoded())
        #expect(decoded == stored)
    }

    @Test
    func defaultsAreTheSchemaDefaults() {
        let envelope = InboxEnvelope(id: "m", content: InboxEnvelope.Content(title: "t"))
        #expect(envelope.source.channel == "api")
        #expect(envelope.source.mode == "native")
        #expect(envelope.classification.type == "promotional")
        #expect(envelope.content.format == "blocks")
        #expect(envelope.content.actions.isEmpty)
        #expect(envelope.state.readAt == nil)
        #expect(envelope.state.dismissedAt == nil)
        #expect(envelope.state.pinned == false)
        #expect(envelope.consent.basis == "inbox_optin")
    }
}

#endif
