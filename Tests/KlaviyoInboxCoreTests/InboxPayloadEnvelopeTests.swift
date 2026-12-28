//
//  InboxPayloadEnvelopeTests.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 12/10/26.
//

import Foundation
import KlaviyoInboxCore
import KlaviyoInboxTestSupport
#if canImport(Testing)
import Testing

/// The envelope rules a push is captured by: the thumbnail rule and attribution stringification.
@Suite
struct InboxPayloadEnvelopeTests {
    private let received = Date(timeIntervalSince1970: 1_800_000_000)

    private func parse(_ json: String) -> InboxRecord? {
        InboxPayloadParser.parse(userInfo: InboxPayloadFixtures.userInfo(json), receivedAt: received)
    }

    private func media(url: String = "https://example.com/a", type: String?) -> String {
        let typeMember = type.map { #", "rich-media-type": "\#($0)""# } ?? ""
        return #""rich-media": "\#(url)"\#(typeMember)"#
    }

    // MARK: Thumbnail rule

    @Test(arguments: [
        "jpg", "jpeg", "png", "gif", "webp",
        "image/jpeg", "image/png", "image/gif", "image/webp",
        "JPG", "PNG", "Image/JPEG", "IMAGE/PNG", "WebP", " png "
    ])
    func anImageTypeFillsTheThumbnail(type: String) throws {
        let record = try #require(parse(InboxPayloadFixtures.minimal(media(type: type))))
        #expect(record.thumbnailURL == URL(string: "https://example.com/a"), Comment(rawValue: type))
    }

    @Test
    func aMissingTypeFillsTheThumbnail() throws {
        let record = try #require(parse(InboxPayloadFixtures.minimal(media(type: nil))))
        #expect(record.thumbnailURL == URL(string: "https://example.com/a"))
    }

    @Test(arguments: ["mp4", "video/mp4", "MP4", "gif89", "image/svg+xml", "application/pdf", "audio/mpeg"])
    func aNonImageTypeLeavesTheThumbnailNil(type: String) throws {
        let record = try #require(parse(InboxPayloadFixtures.minimal(media(type: type))))
        #expect(record.thumbnailURL == nil, Comment(rawValue: type))
        guard case let .push(push) = record.content else {
            Issue.record("expected push content")
            return
        }
        #expect(push.media == InboxRecordMedia(url: URL(string: "https://example.com/a")!, type: type), "full media is always kept")
    }

    @Test
    func noRichMediaMeansNoThumbnailAndNoMedia() throws {
        let record = try #require(parse(InboxPayloadFixtures.minimal()))
        #expect(record.thumbnailURL == nil)
        guard case let .push(push) = record.content else {
            Issue.record("expected push content")
            return
        }
        #expect(push.media == nil)
    }

    // MARK: Attribution

    private func attribution(_ metadata: String) throws -> [String: String] {
        let json = #"{"aps": {"alert": "Hi"}, "body": {"_k": {"tm": "t", "c": "AbC123", "timestamp": "\#(InboxPayloadFixtures.timestamp)"\#(metadata)}}}"#
        return try #require(parse(json)).attribution.properties
    }

    @Test
    func attributionHoldsEveryKEntryExceptTheDeviceToken() throws {
        let properties = try attribution(#", "pt": "device-token", "$flow": "F1", "t": "x""#)
        #expect(properties == [
            "tm": "t", "c": "AbC123", "timestamp": InboxPayloadFixtures.timestamp, "$flow": "F1", "t": "x"
        ])
    }

    @Test
    func attributionStringifiesBooleansNumbersNestedValuesAndDropsNull() throws {
        let properties = try attribution(
            #", "yes": true, "no": false, "int": 3, "float": 1.5, "nested": {"b": 1, "a": [1, 2]}, "gone": null"#
        )
        #expect(properties["yes"] == "1")
        #expect(properties["no"] == "0")
        #expect(properties["int"] == "3")
        #expect(properties["float"] == "1.5")
        #expect(properties["nested"] == #"{"a":[1,2],"b":1}"#, "compact JSON with sorted keys")
        #expect(properties["gone"] == nil)
    }

    @Test
    func attributionAndTheStoredRawPropertiesAgreeOnTheKeys() throws {
        let record = try #require(parse(InboxPayloadFixtures.full))
        let raw = try #require(JSONSerialization.jsonObject(with: record.attribution.rawProperties) as? [String: Any])
        #expect(Set(raw.keys) == Set(record.attribution.properties.keys))
    }
}

#endif
