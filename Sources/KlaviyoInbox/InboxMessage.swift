//
//  InboxMessage.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 11/4/26.
//

import Foundation
import KlaviyoFoundation

/// What a tap on a message or one of its buttons does. The host performs the navigation; the SDK never
/// opens a destination on its own.
///
/// Raw-value structs rather than enums, so a later release can add a value without breaking a host's
/// exhaustive `switch`. The values come from the push action types, so the two cannot drift apart.
public struct InboxDestinationType: Hashable, Sendable {
    public let rawValue: String

    /// Open the app with no further navigation.
    public static let openApp = InboxDestinationType(rawValue: ActionType.openApp.rawValue)
    /// Route ``InboxDestination/url`` through the app's deep link handling.
    public static let deepLink = InboxDestinationType(rawValue: ActionType.deepLink.rawValue)
    /// Open ``InboxDestination/url``, one of the schemes the SDK allows for action buttons.
    public static let openUrl = InboxDestinationType(rawValue: ActionType.openUrl.rawValue)
}

/// Where a message or button leads.
public struct InboxDestination: Hashable, Sendable {
    public let type: InboxDestinationType
    /// Nil for ``InboxDestinationType/openApp``.
    public let url: URL?
}

/// A button on a message.
public struct InboxAction: Hashable, Sendable {
    /// Identifies the selected button for metrics.
    public let id: String
    public let label: String
    public let destination: InboxDestination
}

/// How a message reached the inbox. A raw-value struct so a later release can add a delivery, such as a
/// server-fetched record, without breaking a host's exhaustive `switch`.
public struct InboxMessageDelivery: Hashable, Sendable {
    public let rawValue: String

    /// Captured on this device from a delivered push.
    public static let captured = InboxMessageDelivery(rawValue: "captured")
    public static let server = InboxMessageDelivery(rawValue: "server")
    public static let external = InboxMessageDelivery(rawValue: "external")
}

/// A message's local state.
public struct InboxMessageState: Hashable, Sendable {
    public let isRead: Bool
    public let isArchived: Bool
}

/// The badge instructions a push carried. Parsed and kept for the host to read; the inbox's own unread
/// count is separate. Every value is optional because a push sets only some of them.
public struct InboxBadge: Hashable, Sendable {
    /// `aps.badge`.
    public let apsBadge: Int?
    /// The Klaviyo badge configuration, such as `set_count`.
    public let config: String?
    public let value: Int?
    /// `notification_count`.
    public let notificationCount: Int?
}

/// A message in the inbox.
public struct InboxMessage: Hashable, Sendable {
    /// Opaque. Stable for the life of the message.
    public let id: String
    public let title: String?
    public let body: String?
    /// An image the host downloads and caches. Nil when the message has none or its media is not an image.
    public let thumbnailURL: URL?
    /// What tapping the message does.
    public let defaultDestination: InboxDestination
    /// The host downloads and caches the media. Only the URL is stored.
    public let mediaURL: URL?
    public let mediaType: String?
    public let customData: [String: String]
    /// In the order the push configured them.
    public let actions: [InboxAction]
    /// Server send time, from the push's `_k.timestamp`. Always present: a push without a valid timestamp
    /// is not captured to the inbox.
    public let sentAt: Date
    /// When this device captured the push.
    public let receivedAt: Date
    public let badge: InboxBadge?
    public let delivery: InboxMessageDelivery
    public let state: InboxMessageState
    /// Every entry of the push's `_k` except the device token, values as strings: a boolean is `"1"` or
    /// `"0"`, a number its text, a nested value compact JSON with sorted keys, and null is dropped.
    public let attribution: [String: String]
    /// The push's full `_k` as JSON, with the device push token removed. Click events draw their
    /// attribution fields from it. Not part of the public API.
    let attributionJSON: Data?
}
