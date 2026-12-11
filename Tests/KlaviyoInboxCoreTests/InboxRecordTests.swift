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
    private func pushContent() throws -> InboxPushContent {
        try InboxPushContent(
            title: "Title",
            body: "Body",
            media: InboxRecordMedia(url: #require(URL(string: "https://example.com/i.png")), type: "png"),
            actions: [
                InboxAction(id: "a", label: "A", destination: .openApp),
                try InboxAction(
                    id: "b",
                    label: "B",
                    destination: .openUrl(#require(URL(string: "https://x.com")))
                ),
                InboxAction(id: "c", label: "C", destination: .deepLink(#require(URL(string: "myapp://c"))))
            ],
            customData: ["k": "v"],
            badge: InboxBadge(apsBadge: 1, config: "set_count", value: 2, notificationCount: 3),
            receivedAt: Date(timeIntervalSince1970: 200)
        )
    }

    @Test
    func pushContentSurvivesAnEncodeAndDecode() throws {
        let content = try InboxRecordContent.push(pushContent())
        let blob = try content.encoded()
        let decoded = InboxRecordContent.decode(
            type: content.typeString,
            blob: blob,
            fallback: InboxPushContent(receivedAt: .distantPast)
        )
        #expect(decoded == content)
    }

    @Test
    func aTypeWithNoCaseKeepsItsRawTypeAndJSONVerbatim() throws {
        let json = Data(#"{"code":"SAVE10","nested":{"a":[1,2]}}"#.utf8)
        let content = InboxRecordContent.unknown(type: "coupon", json: json)
        #expect(content.typeString == "coupon")
        let blob = try content.encoded()
        let decoded = InboxRecordContent.decode(
            type: "coupon",
            blob: blob,
            fallback: InboxPushContent(receivedAt: .distantPast)
        )
        #expect(decoded == .unknown(type: "coupon", json: json))
    }

    @Test
    func anUnreadablePushBlobFallsBackToCaptureDefaultsAndReportsIt() {
        let fallback = InboxPushContent(title: "T", body: "B", receivedAt: Date(timeIntervalSince1970: 5))
        var reported = false
        let decoded = InboxRecordContent.decode(
            type: "push", blob: Data("not json".utf8), fallback: fallback
        ) { reported = true }
        #expect(decoded == .push(fallback))
        #expect(reported)
        #expect(fallback.actions.isEmpty)
        #expect(fallback.customData.isEmpty)
        #expect(fallback.media == nil)
        #expect(fallback.badge == nil)
    }

    @Test
    func aMissingPushBlobFallsBackToCaptureDefaults() {
        let fallback = InboxPushContent(receivedAt: Date(timeIntervalSince1970: 5))
        #expect(InboxRecordContent.decode(type: "push", blob: nil, fallback: fallback) == .push(fallback))
    }

    @Test
    func defaultsAreEmptyAndOpenApp() {
        let record = InboxRecord(
            attribution: InboxAttribution(transmissionID: "tm", companyID: "AbC123", rawProperties: Data()),
            sentAt: Date(timeIntervalSince1970: 0),
            content: .push(InboxPushContent(receivedAt: Date(timeIntervalSince1970: 0)))
        )
        #expect(record.defaultDestination == .openApp)
        #expect(record.thumbnailURL == nil)
        #expect(record.attribution.properties.isEmpty)
        guard case let .push(push) = record.content else {
            Issue.record("expected push content")
            return
        }
        #expect(push.actions.isEmpty)
        #expect(push.customData.isEmpty)
        #expect(push.badge == nil)
        #expect(push.media == nil)
    }
}

#endif
