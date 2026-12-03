//
//  InboxEnvelopeTests.swift
//  klaviyo-swift-sdk
//

import Foundation
import KlaviyoInboxCore
import KlaviyoInboxTestSupport
#if canImport(Testing)
import Testing

@Suite
struct InboxEnvelopeTests {
    private func decode(_ json: String) throws -> InboxEnvelope {
        try InboxEnvelope(json: Data(json.utf8))
    }

    // MARK: - Lenient decoding

    @Test
    func anUnknownChannelTypeFormatTemplateAndBasisSurvive() throws {
        let envelope = try decode("""
        {"id": "m1", "created_at": "2026-11-01T10:00:00Z",
         "source": {"channel": "carrier_pigeon", "mode": "teleported"},
         "classification": {"type": "promotional", "topic": "x"},
         "content": {"title": "Hi", "format": "carved_into_stone"},
         "presentation": {"template": "billboard"},
         "consent": {"basis": "vibes"}}
        """)
        #expect(envelope.source.channel == "carrier_pigeon")
        #expect(envelope.source.mode == "teleported")
        #expect(envelope.content.format == "carved_into_stone")
        #expect(envelope.presentation.template == "billboard")
        #expect(envelope.consent.basis == "vibes")
    }

    @Test
    func anUnknownBlockTypeIsKeptWholeAmongKnownOnes() throws {
        let envelope = try decode("""
        {"id": "m1", "content": {"title": "Hi", "blocks": [
          {"type": "text", "text": "First"},
          {"type": "carousel", "slides": [{"image_url": "https://x/1.png"}], "extra": 1},
          {"type": "text", "text": "Last"}
        ]}}
        """)
        #expect(envelope.content.blocks.count == 3)
        #expect(envelope.content.blocks[0] == .text("First"))
        #expect(envelope.content.blocks[2] == .text("Last"))
        guard case let .unknown(type, json) = envelope.content.blocks[1] else {
            Issue.record("the carousel block was not kept as unknown")
            return
        }
        #expect(type == "carousel")
        let object = try #require(JSONSerialization.jsonObject(with: json) as? [String: Any])
        #expect(object["extra"] as? Int == 1)
    }

    @Test
    func aBlockThatIsNotAnObjectBecomesUnknownInsteadOfDroppingTheMessage() throws {
        let envelope = try decode(#"{"id": "m1", "content": {"title": "Hi", "blocks": ["oops", 7]}}"#)
        #expect(envelope.content.blocks.count == 2)
        for block in envelope.content.blocks {
            guard case .unknown = block else {
                Issue.record("a non-object block should be unknown")
                return
            }
        }
    }

    @Test
    func aMessageMissingIdOrTitleFailsWithThatReason() {
        #expect(throws: InboxEnvelopeError.missingID) { try decode(#"{"content": {"title": "Hi"}}"#) }
        #expect(throws: InboxEnvelopeError.missingTitle) { try decode(#"{"id": "m1", "content": {"preview": "x"}}"#) }
        #expect(throws: InboxEnvelopeError.missingTitle) { try decode(#"{"id": "m1"}"#) }
    }

    @Test
    func aMessageWithOnlyIdAndTitleDecodesWithDefaults() throws {
        let envelope = try decode(#"{"id": "m1", "content": {"title": "Hi"}}"#)
        #expect(envelope.source.channel == "api")
        #expect(envelope.source.mode == "native")
        #expect(envelope.classification.type == "promotional")
        #expect(envelope.content.format == "blocks")
        #expect(envelope.consent.basis == "inbox_optin")
        #expect(envelope.state.pinned == false)
    }

    @Test
    func datesDecodeFromISO8601StringsAndEpochNumbers() throws {
        let envelope = try decode("""
        {"id": "m1", "created_at": "2026-11-01T10:00:00Z", "expires_at": 1800000000,
         "content": {"title": "Hi"},
         "state": {"read_at": "2026-11-02T10:00:00Z", "dismissed_at": null}}
        """)
        #expect(envelope.createdAt == Date(iso8601: "2026-11-01T10:00:00Z"))
        #expect(envelope.expiresAt == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(envelope.state.readAt == Date(iso8601: "2026-11-02T10:00:00Z"))
        #expect(envelope.state.dismissedAt == nil)
    }

    @Test
    func extraFieldsAndWronglyTypedOptionalsDoNotFailTheMessage() throws {
        let envelope = try decode("""
        {"id": "m1", "created_at": {"nested": true}, "unexpected": [1, 2],
         "source": {"channel": 7, "flow_id": 9},
         "classification": {"priority": "high", "extras": {"a": 1, "b": {"c": 2}}},
         "content": {"title": "Hi", "image_url": 12, "blocks": "not an array"}}
        """)
        #expect(envelope.createdAt == nil)
        #expect(envelope.source.channel == "api", "an unreadable channel falls back, never drops")
        #expect(envelope.source.flowID == nil)
        #expect(envelope.classification.priority == nil)
        #expect(envelope.classification.extras == ["a": "1"], "only scalar extras survive")
        #expect(envelope.content.imageURL == nil)
        #expect(envelope.content.blocks.isEmpty)
    }

    @Test
    func anEnvelopeRoundTripsIncludingAnUnknownBlock() throws {
        let original = try decode("""
        {"id": "m1", "created_at": "2026-11-01T10:00:00Z",
         "source": {"channel": "email", "mode": "derived", "dedupe_key": "d1"},
         "classification": {"type": "account", "topic": "t", "priority": 2, "extras": {"k": "v"}},
         "content": {"locale": "en-US", "title": "Hi", "preview": "p",
                     "image_url": "https://x/i.png", "format": "blocks",
                     "blocks": [{"type": "text", "text": "t"},
                                {"type": "image", "url": "https://x/a.png", "alt": "a"},
                                {"type": "button", "id": "b", "label": "L",
                                 "action": {"type": "open_url", "url": "https://x"}},
                                {"type": "carousel", "slides": []}],
                     "detail_url": "https://x/d", "actions": [{"id": "a", "type": "open_app"}]},
         "presentation": {"template": "card"},
         "state": {"pinned": true, "read_at": "2026-11-02T00:00:00Z"},
         "consent": {"subscription_type": "email", "basis": "source_channel_consent"}}
        """)
        let decoded = try InboxEnvelope(json: original.encoded())
        #expect(decoded.id == original.id)
        #expect(decoded.createdAt == original.createdAt)
        #expect(decoded.source == original.source)
        #expect(decoded.classification == original.classification)
        #expect(decoded.content.blocks.count == 4)
        #expect(decoded.content.detailURL == URL(string: "https://x/d"))
        #expect(decoded.presentation == original.presentation)
        #expect(decoded.state == original.state)
        #expect(decoded.consent == original.consent)
    }
}

#endif
