//
//  InboxPayloadParserTests.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 10/8/26.
//

import Foundation
import KlaviyoInboxCore
import KlaviyoInboxTestSupport
#if canImport(Testing)
import Testing

@Suite
struct InboxPayloadParserTests {
    private let received = Date(timeIntervalSince1970: 1_800_000_000)
    private let transmissionID = InboxPayloadFixtures.transmissionID

    private func parse(_ json: String) -> ParsedPush? {
        InboxPayloadParser.parse(userInfo: InboxPayloadFixtures.userInfo(json), receivedAt: received)
    }

    private func url(_ string: String) throws -> URL {
        try #require(URL(string: string))
    }

    /// The button blocks' actions, in content order.
    private func buttonActions(_ push: ParsedPush) -> [InboxEnvelope.Action] {
        push.envelope.content.blocks.compactMap { block in
            guard case let .button(_, _, action) = block else { return nil }
            return action
        }
    }

    // MARK: Push mapping

    @Test
    func fullPayloadMapsThePushOntoTheEnvelope() throws {
        let push = try #require(parse(InboxPayloadFixtures.full))
        let envelope = push.envelope
        #expect(envelope.id == transmissionID)
        #expect(push.companyID == InboxPayloadFixtures.companyID)
        #expect(envelope.createdAt == Date(timeIntervalSince1970: 1_791_460_800))
        #expect(envelope.content.title == "Sale")
        #expect(envelope.content.preview == "50% off")
        #expecttry (envelope.content.imageURL == url("https://example.com/i.png"))
        #expect(envelope.content.format == InboxEnvelope.Value.blocks)
        #expect(envelope.content.blocks.first == .text("50% off"))
    }

    @Test
    func theSourceIsADerivedPushWithTheTransmissionIDAsTheDedupeKey() throws {
        let source = try #require(parse(InboxPayloadFixtures.full)).envelope.source
        #expect(source.channel == InboxEnvelope.Value.push)
        #expect(source.mode == InboxEnvelope.Value.derived)
        #expect(source.sourceSendID == transmissionID)
        #expect(source.dedupeKey == transmissionID)
    }

    @Test
    func classificationAndConsentAreThePromotionalSourceChannelDefaults() throws {
        let envelope = try #require(parse(InboxPayloadFixtures.full)).envelope
        #expect(envelope.classification.type == InboxEnvelope.Value.promotional)
        #expect(envelope.consent.basis == InboxEnvelope.Value.sourceChannelConsent)
        #expect(envelope.state.readAt == nil)
        #expect(envelope.state.dismissedAt == nil)
        #expect(envelope.state.pinned == false)
    }

    @Test
    func theTapDeepLinkBecomesTheDefaultAction() throws {
        let envelope = try #require(parse(InboxPayloadFixtures.full)).envelope
        #expect(envelope.content.actions == [
            InboxEnvelope.Action(type: InboxEnvelope.Value.deepLink, url: "myapp://home")
        ])
    }

    // MARK: Identity and gating

    /// A payload whose `_k` holds `tm` and `timestamp` plus the given extra members, so `c` can vary.
    private func parseMetadata(_ members: String) -> ParsedPush? {
        let extra = members.isEmpty ? "" : ", \(members)"
        return parse(
            #"{"body": {"_k": {"tm": "\#(transmissionID)", "timestamp": "\#(InboxPayloadFixtures.timestamp)"\#(extra)}}}"#
        )
    }

    @Test
    func companyIDIsReadAndTrimmedFromKlaviyoMetadata() throws {
        #expect(parse(InboxPayloadFixtures.full)?.companyID == InboxPayloadFixtures.companyID)
        #expect(parseMetadata(#""c": "  AbC123  ""#)?.companyID == "AbC123")
        #expect(parseMetadata(#""c": 123456"#)?.companyID == "123456")
    }

    @Test
    func payloadWithoutCompanyIDIsNotParsed() {
        #expect(parseMetadata("") == nil)
        #expect(parseMetadata(#""c": """#) == nil)
        #expect(parseMetadata(#""c": "   ""#) == nil)
        #expect(parseMetadata(#""c": null"#) == nil)
        #expect(parseMetadata(#""c": {"x": 1}"#) == nil)
    }

    @Test
    func payloadWithoutKlaviyoMetadataIsNotParsed() {
        #expect(parse(#"{"aps": {"alert": "hi"}}"#) == nil)
        #expect(!(InboxPayloadParser.hasKlaviyoMetadata(InboxPayloadFixtures.userInfo(#"{"aps": {}}"#))))
    }

    @Test
    func metadataThatIsNotADictionaryIsNotParsedAndDoesNotCrash() {
        #expect(parse(#"{"body": {"_k": "test_deep_link_regression"}}"#) == nil)
        #expect(!(InboxPayloadParser.hasKlaviyoMetadata(
            InboxPayloadFixtures.userInfo(#"{"body": {"_k": "x"}}"#)
        )))
    }

    @Test
    func missingOrEmptyTransmissionIDIsNotParsedButIsKlaviyoMetadata() {
        #expect(parse(#"{"body": {"_k": {"$flow": "F1"}}}"#) == nil)
        #expect(parse(#"{"body": {"_k": {"tm": ""}}}"#) == nil)
        #expect(InboxPayloadParser.hasKlaviyoMetadata(
            InboxPayloadFixtures.userInfo(#"{"body": {"_k": {"tm": ""}}}"#)
        ))
    }

    @Test
    func numericTransmissionIDIsStringified() {
        let json = #"{"body": {"_k": {"tm": 12345, "c": "AbC123", "timestamp": "\#(InboxPayloadFixtures.timestamp)"}}}"#
        #expect(parse(json)?.envelope.id == "12345")
    }

    @Test
    func bodyAsNonDictionaryIsNotParsed() {
        #expect(parse(#"{"body": "plain string"}"#) == nil)
    }

    // MARK: Send time

    @Test
    func unparseableMissingOrNonFiniteTimestampsAreNotParsed() {
        for value in [#""timestamp": "garbage""#, "", #""timestamp": "nan""#, #""timestamp": "inf""#] {
            let json = #"{"body": {"_k": {"tm": "t", "c": "AbC123"\#(value.isEmpty ? "" : ", " + value)}}}"#
            #expect(parse(json) == nil, Comment(rawValue: value))
        }
    }

    @Test
    func timestampAcceptsFractionsAndEpochNumbers() throws {
        let base = Date(timeIntervalSince1970: 1_791_460_800)
        let cases: [(String, Date)] = [
            (#""2026-10-08T12:00:00.500Z""#, base.addingTimeInterval(0.5)),
            ("1791460800", base),
            ("1791460800000", base)
        ]
        for (value, expected) in cases {
            let json = #"{"body": {"_k": {"tm": "t", "c": "AbC123", "timestamp": \#(value)}}}"#
            #expect(parse(json)?.envelope.createdAt == expected, Comment(rawValue: value))
        }
    }

    // MARK: Title and body

    @Test
    func alertAsBareStringBecomesThePreviewAndTheTextBlock() throws {
        let push = try #require(parse(InboxPayloadFixtures.minimal(#""aps": {"alert": "Hello"}"#)))
        #expect(push.envelope.content.title == "")
        #expect(push.envelope.content.preview == "Hello")
        #expect(push.envelope.content.blocks == [.text("Hello")])
    }

    @Test
    func missingAlertStillParsesWithNoPreviewAndNoTextBlock() throws {
        let push = try #require(parse(InboxPayloadFixtures.minimal()))
        #expect(push.envelope.content.title == "")
        #expect(push.envelope.content.preview == nil)
        #expect(push.envelope.content.blocks.isEmpty)
    }

    @Test
    func alertWithLocalizationKeysOnlyKeepsTheTitle() throws {
        let alert = #""aps": {"alert": {"title": "T", "loc-key": "K", "loc-args": ["a"]}}"#
        let push = try #require(parse(InboxPayloadFixtures.minimal(alert)))
        #expect(push.envelope.content.title == "T")
        #expect(push.envelope.content.preview == nil)
    }

    // MARK: Default action

    @Test
    func deepLinkWinsThenWebUrlThenOpenApp() throws {
        let both = #""url": "myapp://a", "web_url": "https://b.com""#
        #expect(parse(InboxPayloadFixtures.minimal(both))?.envelope.content.actions == [
            InboxEnvelope.Action(type: InboxEnvelope.Value.deepLink, url: "myapp://a")
        ])
        #expect(parse(InboxPayloadFixtures.minimal(#""web_url": "https://b.com""#))?.envelope.content.actions == [
            InboxEnvelope.Action(type: InboxEnvelope.Value.openUrl, url: "https://b.com")
        ])
        #expect(parse(InboxPayloadFixtures.minimal())?.envelope.content.actions == [
            InboxEnvelope.Action(type: InboxEnvelope.Value.openApp)
        ])
    }

    @Test
    func aDisallowedWebUrlSchemeFallsBackToOpenApp() throws {
        for scheme in ["javascript:alert(1)", "file:///etc/passwd", "smsto:123"] {
            let push = try #require(parse(InboxPayloadFixtures.minimal(#""web_url": "\#(scheme)""#)))
            #expect(push.envelope.content.actions == [InboxEnvelope.Action(type: InboxEnvelope.Value.openApp)])
        }
    }

    // MARK: Action buttons

    private func buttonsJSON(_ buttons: String) -> String {
        let metadata = #""tm": "t", "c": "AbC123", "timestamp": "\#(InboxPayloadFixtures.timestamp)""#
        return #"{"body": {"_k": {\#(metadata)}, "action_buttons": \#(buttons)}, "send_to_inbox": true}"#
    }

    private func buttons(_ json: String) throws -> [InboxEnvelope.Action] {
        try buttonActions(#require(parse(buttonsJSON(json))))
    }

    @Test
    func buttonsBecomeButtonBlocksWithTheirActionAndLabel() throws {
        let parsed = try buttons(#"[{"id": "a", "action": "deep_link", "label": "Shop", "url": "myapp://sale"}]"#)
        #expect(parsed == [InboxEnvelope.Action(id: "a", type: InboxEnvelope.Value.deepLink, url: "myapp://sale")])
    }

    @Test
    func fullPayloadKeepsValidButtonsInOrderAndDropsUnknownTypes() throws {
        let push = try #require(parse(InboxPayloadFixtures.full))
        let buttons = buttonActions(push)
        #expect(buttons.map(\.id) == ["a1", "a3"])
        #expect(buttons.map(\.type) == [InboxEnvelope.Value.deepLink, InboxEnvelope.Value.openUrl])
        let labels = push.envelope.content.blocks.compactMap { block -> String? in
            guard case let .button(_, label, _) = block else { return nil }
            return label
        }
        #expect(labels == ["Shop", "Web"])
    }

    @Test
    func atMostThreeValidButtonsAreKept() throws {
        let invalid = #"{"id": "bad", "action": "deep_link", "label": "x"}"#
        let valid = (1...5).map { #"{"id": "\#($0)", "action": "open_app", "label": "B\#($0)"}"# }
        let kept = try buttons("[\(([invalid] + valid).joined(separator: ","))]")
        #expect(kept.map(\.id) == ["1", "2", "3"], "a dropped button does not count toward the cap")
    }

    @Test
    func missingOrNonArrayActionButtonsMeansNoButtons() throws {
        #expecttry (#require(parse(InboxPayloadFixtures.minimal())).envelope.content.blocks.isEmpty)
        #expecttry (buttons(#""oops""#).isEmpty)
        #expecttry (buttons("[]").isEmpty)
    }

    // MARK: Push extras (stored, not public)

    @Test
    func payloadExtrasKeepTheBadgeTransportAndCollapseID() throws {
        let extras = try #require(parse(InboxPayloadFixtures.full)).extras
        #expect(extras.badge == InboxBadge(apsBadge: 3, config: "set_count", value: 5, notificationCount: 7))
        #expect(extras.transport == InboxTransportFlags(
            mutableContent: true, contentAvailable: false, priority: "10", sound: "default"
        ))
    }

    @Test
    func noBadgeKeysMeansNilBadgeAndEmptyTransport() throws {
        let extras = try #require(parse(InboxPayloadFixtures.minimal())).extras
        #expect(extras.badge == nil)
        #expect(extras.transport == InboxTransportFlags())
    }

    @Test
    func eachBadgeKeyAloneProducesABadge() throws {
        let cases: [(String, InboxBadge)] = [
            (#""aps": {"badge": 4}"#, InboxBadge(apsBadge: 4)),
            (#""badge_config": "increment_one""#, InboxBadge(config: "increment_one")),
            (#""badge_value": "8""#, InboxBadge(value: 8)),
            (#""notification_count": 2"#, InboxBadge(notificationCount: 2))
        ]
        for (members, expected) in cases {
            #expect(parse(InboxPayloadFixtures.minimal(members))?.extras.badge == expected, Comment(rawValue: members))
        }
    }

    @Test
    func transportFlagsAcceptBooleansAndNumbers() throws {
        let transport = try #require(parse(InboxPayloadFixtures.minimal(
            #""aps": {"mutable-content": true, "content-available": 0}"#
        ))?.extras.transport)
        #expect(transport.mutableContent == true)
        #expect(transport.contentAvailable == false)
    }

    // MARK: send_to_inbox

    @Test
    func onlyATopLevelTrueOptsIn() {
        func sends(_ json: String) -> Bool {
            InboxPayloadParser.sendsToInbox(InboxPayloadFixtures.userInfo(json))
        }
        #expect(sends(#"{"send_to_inbox": true}"#))
        #expect(sends(#"{"send_to_inbox": 1}"#))
        #expect(sends(#"{"send_to_inbox": "true"}"#))
        #expect(!sends(#"{"send_to_inbox": false}"#))
        #expect(!sends(#"{"send_to_inbox": 0}"#))
        #expect(!sends(#"{"send_to_inbox": "yes"}"#))
        #expect(!sends(#"{"send_to_inbox": null}"#))
        #expect(!sends("{}"))
    }

    // MARK: Attribution

    @Test
    func attributionKeepsTheMetadataWithoutTheDeviceToken() throws {
        let push = try #require(parse(InboxPayloadFixtures.full))
        let attribution = try #require(push.attribution)
        let properties = try #require(JSONSerialization.jsonObject(with: attribution) as? [String: Any])
        #expect(properties["pt"] == nil)
        #expect(properties["tm"] as? String == transmissionID)
        #expect(properties["$flow"] as? String == "F1")
    }

    @Test
    func payloadWithUnrepresentableValuesStillParses() throws {
        let userInfo: [AnyHashable: Any] = [
            "body": ["_k": ["tm": "t", "c": "AbC123", "timestamp": InboxPayloadFixtures.timestamp, "pt": "x"]],
            "send_to_inbox": true,
            "weird": [Double.nan, Data([1]), Date(timeIntervalSince1970: 0)],
            7: "non-string key"
        ]
        let push = try #require(InboxPayloadParser.parse(userInfo: userInfo, receivedAt: received))
        #expect(push.envelope.id == "t")
    }
}

#endif
