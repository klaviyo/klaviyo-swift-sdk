//
//  InboxPayloadParser.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 10/8/26.
//

import Foundation
import KlaviyoFoundation

/// A delivered Klaviyo push, mapped into the inbox envelope plus the payload details the envelope has no
/// field for. `extras` are kept only in the stored payload blob.
package struct ParsedPush: Equatable {
    package var envelope: InboxEnvelope
    /// `_k.c`: the company the store files the message under.
    package var companyID: String
    /// `_k` with the device push token removed. Click events read their attribution from it.
    package var attribution: Data?
    package var extras: InboxPushExtras

    package init(
        envelope: InboxEnvelope,
        companyID: String,
        attribution: Data? = nil,
        extras: InboxPushExtras = InboxPushExtras()
    ) {
        self.envelope = envelope
        self.companyID = companyID
        self.attribution = attribution
        self.extras = extras
    }
}

/// Normalizes a delivered Klaviyo push `userInfo` into the inbox envelope, using the push mapping:
/// the push title becomes the message title, the body the preview, the rich-media image the image, the
/// body one text block, the tap deep link the default action, and each action button a button block.
///
/// Pure and total: it never throws, and anything it cannot read becomes `nil` or is skipped.
package enum InboxPayloadParser {
    package static let maxActions = 3

    private enum PayloadKey {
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
        static let mutableContent = "mutable-content"
        static let contentAvailable = "content-available"
        static let priority = "priority"
        static let sound = "sound"
        static let collapseID = "apns-collapse-id"
        static let sendToInbox = "send_to_inbox"
    }

    /// Whether the payload opts in to the Inbox with a top-level `send_to_inbox` of `true`. Absent,
    /// `false` or unreadable values do not opt in.
    package static func sendsToInbox(_ userInfo: [AnyHashable: Any]) -> Bool {
        let value = PayloadValue.dictionary(userInfo)?[PayloadKey.sendToInbox]
        if let string = value as? String { return string.lowercased() == "true" }
        return InboxPayload.bool(value) ?? false
    }

    /// Whether the payload carries Klaviyo `_k` metadata, regardless of whether it is usable.
    package static func hasKlaviyoMetadata(_ userInfo: [AnyHashable: Any]) -> Bool {
        klaviyoMetadata(in: userInfo) != nil
    }

    /// `nil` when the payload is not a Klaviyo push or has no usable `_k.tm` (the message id and dedupe
    /// key), `_k.c` (the company the message is filed under) or `_k.timestamp` (the send time). A company
    /// or send time is never guessed.
    package static func parse(userInfo: [AnyHashable: Any], receivedAt: Date) -> ParsedPush? {
        guard let metadata = klaviyoMetadata(in: userInfo),
              let transmissionID = InboxPayload.string(metadata[PayloadKey.transmissionID]),
              !transmissionID.isEmpty,
              let companyID = InboxPayload.string(metadata[PayloadKey.companyID])?
              .trimmingCharacters(in: .whitespacesAndNewlines),
              !companyID.isEmpty,
              let createdAt = InboxPayload.date(metadata[PayloadKey.timestamp]) else {
            return nil
        }
        let payload = PayloadValue.dictionary(userInfo) ?? [:]
        let aps = PayloadValue.dictionary(payload[PayloadKey.aps])
        let alert = alertText(from: aps)

        let envelope = InboxEnvelope(
            id: transmissionID,
            createdAt: createdAt,
            source: InboxEnvelope.Source(
                channel: InboxEnvelope.Value.push,
                mode: InboxEnvelope.Value.derived,
                sourceSendID: transmissionID,
                dedupeKey: transmissionID
            ),
            classification: InboxEnvelope.Classification(type: InboxEnvelope.Value.promotional),
            content: InboxEnvelope.Content(
                title: alert.title ?? "",
                preview: alert.body,
                imageURL: InboxPayload.string(payload[PayloadKey.richMedia]).flatMap { URL(string: $0) },
                format: InboxEnvelope.Value.blocks,
                blocks: blocks(for: alert.body, in: userInfo),
                actions: [defaultAction(from: payload)]
            ),
            consent: InboxEnvelope.Consent(basis: InboxEnvelope.Value.sourceChannelConsent)
        )
        let extras = InboxPushExtras(
            badge: badge(from: payload, aps: aps),
            transport: transport(from: payload, aps: aps),
            collapseID: InboxPayload.string(payload[PayloadKey.collapseID])
        )
        return ParsedPush(
            envelope: envelope,
            companyID: companyID,
            attribution: InboxPayload.snapshot(metadata),
            extras: extras
        )
    }

    // MARK: - Private

    /// The push's content as blocks: the body as one text block, then each action button as a button block,
    /// in payload order.
    private static func blocks(for body: String?, in userInfo: [AnyHashable: Any]) -> [InboxEnvelope.Block] {
        var blocks: [InboxEnvelope.Block] = []
        if let body {
            blocks.append(.text(body))
        }
        for button in ActionButtonParser.parse(userInfo: userInfo).prefix(maxActions) {
            blocks.append(.button(
                id: button.id,
                label: button.label,
                action: InboxEnvelope.Action(
                    id: button.id,
                    type: button.destination.type.rawValue,
                    url: button.destination.url?.absoluteString
                )
            ))
        }
        return blocks
    }

    private static func klaviyoMetadata(in userInfo: [AnyHashable: Any]) -> [String: Any]? {
        let payload = PayloadValue.dictionary(userInfo)
        let body = PayloadValue.dictionary(payload?[PayloadKey.body])
        return PayloadValue.dictionary(body?[PayloadKey.metadata])
    }

    private static func alertText(from aps: [String: Any]?) -> (title: String?, body: String?) {
        let alert = aps?[PayloadKey.alert]
        if let text = alert as? String { return (nil, text) }
        let dictionary = PayloadValue.dictionary(alert)
        let title = InboxPayload.string(dictionary?[PayloadKey.title])
        let body = InboxPayload.string(dictionary?[PayloadKey.body])
        return (title, body)
    }

    /// `nil` when no badge key is present, so a payload that never mentions the badge stays nil.
    private static func badge(from payload: [String: Any], aps: [String: Any]?) -> InboxBadge? {
        let badge = InboxBadge(
            apsBadge: InboxPayload.int(aps?[PayloadKey.badge]),
            config: InboxPayload.string(payload[PayloadKey.badgeConfig]),
            value: InboxPayload.int(payload[PayloadKey.badgeValue]),
            notificationCount: InboxPayload.int(payload[PayloadKey.notificationCount])
        )
        let hasAnyValue = badge.apsBadge != nil || badge.config != nil
            || badge.value != nil || badge.notificationCount != nil
        return hasAnyValue ? badge : nil
    }

    private static func transport(from payload: [String: Any], aps: [String: Any]?) -> InboxTransportFlags {
        InboxTransportFlags(
            mutableContent: InboxPayload.bool(aps?[PayloadKey.mutableContent]),
            contentAvailable: InboxPayload.bool(aps?[PayloadKey.contentAvailable]),
            priority: InboxPayload.string(payload[PayloadKey.priority]),
            sound: aps?[PayloadKey.sound] as? String
        )
    }

    /// The message's default tap: the push's deep link, else its web URL, else just open the app. The URLs
    /// go through the same validation as an action button, so a disallowed scheme never reaches a host.
    private static func defaultAction(from payload: [String: Any]) -> InboxEnvelope.Action {
        if let string = InboxPayload.string(payload[PayloadKey.url]), !string.isEmpty,
           ActionButtonDestination(action: .deepLink, url: string) != nil {
            return InboxEnvelope.Action(type: InboxEnvelope.Value.deepLink, url: string)
        }
        if let string = InboxPayload.string(payload[PayloadKey.webURL]), !string.isEmpty,
           ActionButtonDestination(action: .openUrl, url: string) != nil {
            return InboxEnvelope.Action(type: InboxEnvelope.Value.openUrl, url: string)
        }
        return InboxEnvelope.Action(type: InboxEnvelope.Value.openApp)
    }
}

extension ActionButtonDestination {
    package var url: URL? {
        switch self {
        case .openApp: nil
        case let .deepLink(url), let .openUrl(url): url
        }
    }
}

/// Payload details the envelope has no field for. Kept only in the stored payload blob, never in the
/// public model.
package struct InboxPushExtras: Equatable, Codable {
    package var badge: InboxBadge?
    package var transport: InboxTransportFlags?
    /// `apns-collapse-id`, when the payload carries one.
    package var collapseID: String?

    package init(
        badge: InboxBadge? = nil,
        transport: InboxTransportFlags? = nil,
        collapseID: String? = nil
    ) {
        self.badge = badge
        self.transport = transport
        self.collapseID = collapseID
    }
}

/// Badge instructions from the payload. Parsed only: applying the badge stays with the rich-push extension.
package struct InboxBadge: Equatable, Codable {
    package var apsBadge: Int?
    package var config: String?
    package var value: Int?
    package var notificationCount: Int?

    package init(
        apsBadge: Int? = nil,
        config: String? = nil,
        value: Int? = nil,
        notificationCount: Int? = nil
    ) {
        self.apsBadge = apsBadge
        self.config = config
        self.value = value
        self.notificationCount = notificationCount
    }
}

package struct InboxTransportFlags: Equatable, Codable {
    package var mutableContent: Bool?
    package var contentAvailable: Bool?
    package var priority: String?
    package var sound: String?

    package init(
        mutableContent: Bool? = nil,
        contentAvailable: Bool? = nil,
        priority: String? = nil,
        sound: String? = nil
    ) {
        self.mutableContent = mutableContent
        self.contentAvailable = contentAvailable
        self.priority = priority
        self.sound = sound
    }
}
