//
//  InboxPayloadParser.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 10/8/26.
//

import Foundation
import KlaviyoFoundation

/// Normalizes a delivered Klaviyo push `userInfo` into an `InboxRecord`. Pure and total: it never
/// throws, and anything it cannot read becomes `nil` or is skipped.
package enum InboxPayloadParser {
    package static let maxActions = 3

    private enum Key {
        static let aps = "aps"
        static let alert = "alert"
        static let title = "title"
        static let body = "body"
        static let metadata = "_k"
        static let transmissionID = "tm"
        static let companyID = "c"
        static let timestamp = "timestamp"
        static let url = "url"
        static let webURL = "web_url"
        static let richMedia = "rich-media"
        static let richMediaType = "rich-media-type"
        static let keyValuePairs = "key_value_pairs"
        static let badge = "badge"
        static let badgeConfig = "badge_config"
        static let badgeValue = "badge_value"
        static let notificationCount = "notification_count"
        static let sendToInbox = "send_to_inbox"
        static let expiresAt = "expires_at"
    }

    /// Whether the payload opts in to the Inbox with a top-level `send_to_inbox` of `true` or `1`, as a
    /// Boolean, a number, or a string (`"true"` or `"1"`, trimmed and ignoring case), the same values the
    /// Android SDK accepts. Absent, `false`, `0`, other numbers and any other string do not opt in.
    package static func sendsToInbox(_ userInfo: [AnyHashable: Any]) -> Bool {
        let value = PayloadValue.dictionary(userInfo)?[Key.sendToInbox]
        if let string = value as? String {
            let normalized = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return normalized == "true" || normalized == "1"
        }
        return (value as? NSNumber)?.doubleValue == 1
    }

    /// Whether the payload carries Klaviyo `_k` metadata, regardless of whether it is usable.
    package static func hasKlaviyoMetadata(_ userInfo: [AnyHashable: Any]) -> Bool {
        klaviyoMetadata(in: userInfo) != nil
    }

    /// `nil` when the payload is not a Klaviyo push, has no usable `_k.tm` (the dedup key), `_k.c`
    /// (the company the record is filed under) or `_k.timestamp` (the send time messages are ordered by),
    /// or has neither a title nor a body. A company or send time is never guessed.
    ///
    /// A push is a title, a body or both. "Neither" means each is missing or null: presence only. An empty or
    /// whitespace-only title or body is present, so that push is stored. A push with only one of the two is
    /// stored too.
    package static func parse(userInfo: [AnyHashable: Any], receivedAt: Date) -> InboxRecord? {
        guard let metadata = klaviyoMetadata(in: userInfo),
              let transmissionID = InboxPayload.string(metadata[Key.transmissionID]),
              !transmissionID.isEmpty,
              let companyID = InboxPayload.string(metadata[Key.companyID])?
              .trimmingCharacters(in: .whitespacesAndNewlines),
              !companyID.isEmpty,
              let sentAt = InboxPayload.date(metadata[Key.timestamp]) else {
            return nil
        }
        let payload = PayloadValue.dictionary(userInfo) ?? [:]
        let aps = PayloadValue.dictionary(payload[Key.aps])
        let alert = alertText(from: aps)
        guard alert.title != nil || alert.body != nil else { return nil }

        let mediaURL = InboxPayload.string(payload[Key.richMedia]).flatMap { URL(string: $0) }
        let mediaType = InboxPayload.string(payload[Key.richMediaType])
        let content = InboxPushContent(
            title: alert.title,
            body: alert.body,
            media: mediaURL.map { InboxRecordMedia(url: $0, type: mediaType) },
            actions: actions(from: userInfo),
            customData: customData(from: payload[Key.keyValuePairs]),
            badge: badge(from: payload, aps: aps),
            receivedAt: receivedAt
        )
        return InboxRecord(
            attribution: InboxAttribution(
                transmissionID: transmissionID,
                companyID: companyID,
                rawProperties: InboxPayload.snapshot(metadata),
                properties: InboxPayload.attributionProperties(metadata)
            ),
            title: alert.title,
            body: alert.body,
            thumbnailURL: thumbnailURL(mediaURL, mediaType: mediaType),
            defaultDestination: defaultDestination(from: payload),
            sentAt: sentAt,
            expiresAt: expiresAt(payload: payload),
            content: .push(content)
        )
    }

    /// The rich media URL when it is an image: `rich-media-type` is an image or is missing. Image means an
    /// extension (`jpg`, `jpeg`, `png`, `gif`, `webp`) or a MIME type (`image/jpeg`, `image/png`,
    /// `image/gif`, `image/webp`), compared ignoring case. The server's real value format is unverified, so
    /// both forms are accepted. Anything else, such as `mp4` or `video/mp4`, is not a thumbnail.
    package static func thumbnailURL(_ url: URL?, mediaType: String?) -> URL? {
        guard let url else { return nil }
        guard let type = mediaType?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !type.isEmpty else { return url }
        return imageMediaTypes.contains(type) ? url : nil
    }

    private static let imageMediaTypes: Set<String> = [
        "jpg", "jpeg", "png", "gif", "webp",
        "image/jpeg", "image/png", "image/gif", "image/webp"
    ]

    /// The push's top-level `expires_at`, an ISO 8601 string with an offset such as
    /// `"2026-12-24T14:59:11+00:00"`, read with the same parser as `_k.timestamp`. There is no arithmetic and
    /// the send time plays no part.
    ///
    /// `nil` for a push without a valid one: the key is absent, empty, not a string, or not a date (a date
    /// with no offset is not one). The push is captured as usual: a bad value never blocks capture. A value
    /// already in the past is returned as it is; a later purge removes the message.
    package static func expiresAt(payload: [String: Any]) -> Date? {
        guard let string = payload[Key.expiresAt] as? String else { return nil }
        return InboxPayload.date(string)
    }

    // MARK: - Private

    private static func klaviyoMetadata(in userInfo: [AnyHashable: Any]) -> [String: Any]? {
        let payload = PayloadValue.dictionary(userInfo)
        let body = PayloadValue.dictionary(payload?[Key.body])
        return PayloadValue.dictionary(body?[Key.metadata])
    }

    private static func alertText(from aps: [String: Any]?) -> (title: String?, body: String?) {
        let alert = aps?[Key.alert]
        if let text = alert as? String { return (nil, text) }
        let dictionary = PayloadValue.dictionary(alert)
        let title = InboxPayload.string(dictionary?[Key.title])
        let body = InboxPayload.string(dictionary?[Key.body])
        return (title, body)
    }

    /// `nil` when no badge key is present, so a payload that never mentions the badge stays nil.
    private static func badge(from payload: [String: Any], aps: [String: Any]?) -> InboxBadge? {
        let badge = InboxBadge(
            apsBadge: InboxPayload.int(aps?[Key.badge]),
            config: InboxPayload.string(payload[Key.badgeConfig]),
            value: InboxPayload.int(payload[Key.badgeValue]),
            notificationCount: InboxPayload.int(payload[Key.notificationCount])
        )
        let hasAnyValue = badge.apsBadge != nil || badge.config != nil
            || badge.value != nil || badge.notificationCount != nil
        return hasAnyValue ? badge : nil
    }

    private static func defaultDestination(from payload: [String: Any]) -> InboxDestination {
        if let string = InboxPayload.string(payload[Key.url]), !string.isEmpty,
           let destination = InboxDestination(action: .deepLink, url: string) {
            return destination
        }
        if let string = InboxPayload.string(payload[Key.webURL]), !string.isEmpty,
           let destination = InboxDestination(action: .openUrl, url: string) {
            return destination
        }
        return .openApp
    }

    private static func customData(from value: Any?) -> [String: String] {
        guard let dictionary = PayloadValue.dictionary(value) else { return [:] }
        var result: [String: String] = [:]
        for (key, element) in dictionary {
            if let string = InboxPayload.stringified(element) { result[key] = string }
        }
        return result
    }

    private static func actions(from userInfo: [AnyHashable: Any]) -> [InboxAction] {
        Array(ActionButtonParser.parse(userInfo: userInfo).prefix(maxActions))
    }
}
