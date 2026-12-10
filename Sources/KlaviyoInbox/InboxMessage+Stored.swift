//
//  InboxMessage+Stored.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 11/4/26.
//

import Foundation
import KlaviyoInboxCore

/// Maps a stored message to the public model, so no stored type leaves the module. Core's own names
/// (`InboxAction`, `InboxDestination`, `InboxBadge`) are qualified because the public types share them.
extension InboxMessage {
    init(_ stored: StoredInboxMessage) {
        let record = stored.record
        self.init(
            id: stored.id,
            content: InboxContent(record.content),
            title: record.title,
            body: record.body,
            thumbnailURL: record.thumbnailURL,
            defaultDestination: InboxDestination(record.defaultDestination),
            sentAt: stored.sentAt,
            delivery: InboxMessageDelivery(rawValue: stored.delivery),
            state: InboxMessageState(
                isRead: stored.isRead,
                isArchived: stored.isArchived,
                updatedAt: stored.updatedAt
            ),
            attribution: record.attribution.properties,
            expiresAt: stored.expiresAt,
            attributionJSON: record.attribution.rawProperties
        )
    }
}

extension InboxContent {
    init(_ content: InboxRecordContent) {
        switch content {
        case let .push(push):
            self = .push(PushContent(push))
        case let .unknown(type, json):
            self = .unknown(type: type, json: json)
        }
    }
}

extension PushContent {
    init(_ push: InboxPushContent) {
        self.init(
            title: push.title,
            body: push.body,
            media: push.media.map { InboxMedia(url: $0.url, type: $0.type) },
            actions: push.actions.map { action in
                InboxAction(
                    id: action.id,
                    label: action.label,
                    destination: InboxDestination(action.destination)
                )
            },
            customData: push.customData,
            badge: push.badge.map { InboxBadge($0) },
            receivedAt: push.receivedAt
        )
    }
}

extension InboxDestination {
    init(_ destination: KlaviyoInboxCore.InboxDestination) {
        switch destination {
        case .openApp:
            self.init(type: .openApp, url: nil)
        case let .deepLink(url):
            self.init(type: .deepLink, url: url)
        case let .openUrl(url):
            self.init(type: .openUrl, url: url)
        }
    }
}

extension InboxBadge {
    init(_ badge: KlaviyoInboxCore.InboxBadge) {
        self.init(
            apsBadge: badge.apsBadge,
            config: badge.config,
            value: badge.value,
            notificationCount: badge.notificationCount
        )
    }
}
