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

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    /// Open the app with no further navigation.
    public static let openApp = InboxDestinationType(rawValue: ActionType.openApp.rawValue)
    /// Route ``InboxDestination/url`` through the app's deep link handling.
    public static let deepLink = InboxDestinationType(rawValue: ActionType.deepLink.rawValue)
    /// Open ``InboxDestination/url``, one of the schemes the SDK allows for action buttons.
    public static let openUrl = InboxDestinationType(rawValue: ActionType.openUrl.rawValue)
}

/// Which channel a message arrived through.
public struct InboxChannel: Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let push = InboxChannel(rawValue: "push")
    public static let email = InboxChannel(rawValue: "email")
    public static let sms = InboxChannel(rawValue: "sms")
    public static let rcs = InboxChannel(rawValue: "rcs")
    public static let whatsapp = InboxChannel(rawValue: "whatsapp")
    public static let inApp = InboxChannel(rawValue: "in_app")
    public static let api = InboxChannel(rawValue: "api")
    public static let manual = InboxChannel(rawValue: "manual")
    public static let native = InboxChannel(rawValue: "native")
}

/// How the message's content came to be: authored here, derived from another channel's send, or linked to
/// one.
public struct InboxSourceMode: Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let native = InboxSourceMode(rawValue: "native")
    public static let derived = InboxSourceMode(rawValue: "derived")
    public static let linked = InboxSourceMode(rawValue: "linked")
}

/// Where a message came from.
public struct InboxSource: Hashable, Sendable {
    public let channel: InboxChannel
    public let mode: InboxSourceMode
    public let flowID: String?
    public let campaignID: String?
    public let flowMessageID: String?
    public let sourceSendID: String?
    /// Collapses this device's captured copy of a send and the server's copy onto one message.
    public let dedupeKey: String?

    public init(
        channel: InboxChannel,
        mode: InboxSourceMode,
        flowID: String? = nil,
        campaignID: String? = nil,
        flowMessageID: String? = nil,
        sourceSendID: String? = nil,
        dedupeKey: String? = nil
    ) {
        self.channel = channel
        self.mode = mode
        self.flowID = flowID
        self.campaignID = campaignID
        self.flowMessageID = flowMessageID
        self.sourceSendID = sourceSendID
        self.dedupeKey = dedupeKey
    }
}

/// What kind of message this is.
public struct InboxClassification: Hashable, Sendable {
    /// A type this build does not name is kept with its raw server value, so it never drops the message.
    public let type: InboxClassificationType
    public let topic: String?
    /// Sort weight; higher sorts first.
    public let priority: Int?
    /// Free-form key/value pairs the server attached.
    public let extras: [String: String]

    public init(
        type: InboxClassificationType,
        topic: String? = nil,
        priority: Int? = nil,
        extras: [String: String] = [:]
    ) {
        self.type = type
        self.topic = topic
        self.priority = priority
        self.extras = extras
    }
}

public struct InboxClassificationType: Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let promotional = InboxClassificationType(rawValue: "promotional")
    public static let transactional = InboxClassificationType(rawValue: "transactional")
    public static let account = InboxClassificationType(rawValue: "account")
    public static let system = InboxClassificationType(rawValue: "system")
}

/// How a message's content is laid out.
public struct InboxContentFormat: Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let blocks = InboxContentFormat(rawValue: "blocks")
    public static let htmlHosted = InboxContentFormat(rawValue: "html_hosted")
    public static let linkOut = InboxContentFormat(rawValue: "link_out")
}

/// A presentation hint. The SDK never renders a message; the host decides how to show it.
public struct InboxTemplate: Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let card = InboxTemplate(rawValue: "card")
    public static let listItem = InboxTemplate(rawValue: "list_item")
    public static let banner = InboxTemplate(rawValue: "banner")
}

/// Whether the profile's consent allows the message to be shown.
public struct InboxConsentBasis: Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let inboxOptIn = InboxConsentBasis(rawValue: "inbox_optin")
    public static let sourceChannelConsent = InboxConsentBasis(rawValue: "source_channel_consent")
    public static let transactional = InboxConsentBasis(rawValue: "transactional")
}

/// A tap target: a message-level action, or a button block's action.
public struct InboxAction: Hashable, Sendable {
    /// Identifies the selected button for metrics. Empty for a message-level action the server did not name.
    public let id: String
    public let type: InboxDestinationType
    public let url: URL?

    public init(id: String = "", type: InboxDestinationType, url: URL? = nil) {
        self.id = id
        self.type = type
        self.url = url
    }
}

/// One piece of message content.
public enum InboxBlock: Hashable, Sendable {
    case text(String)
    case image(url: URL?, alt: String?)
    case button(id: String, label: String, action: InboxAction)
    /// A block type this build does not know, kept whole so a host, or a later release, can still read it.
    case unknown(type: String, json: Data)
}

/// A message's content.
public struct InboxContent: Hashable, Sendable {
    public let locale: String?
    /// Required by the schema. Empty only if a caller built an ``InboxMessage`` by hand.
    public let title: String
    public let preview: String?
    public let imageURL: URL?
    public let format: InboxContentFormat
    public let blocks: [InboxBlock]
    /// Required when ``format`` is ``InboxContentFormat/htmlHosted`` or ``InboxContentFormat/linkOut``.
    public let detailURL: URL?
    /// Message-level default tap actions.
    public let actions: [InboxAction]

    public init(
        locale: String? = nil,
        title: String,
        preview: String? = nil,
        imageURL: URL? = nil,
        format: InboxContentFormat = .blocks,
        blocks: [InboxBlock] = [],
        detailURL: URL? = nil,
        actions: [InboxAction] = []
    ) {
        self.locale = locale
        self.title = title
        self.preview = preview
        self.imageURL = imageURL
        self.format = format
        self.blocks = blocks
        self.detailURL = detailURL
        self.actions = actions
    }
}

public struct InboxPresentation: Hashable, Sendable {
    public let template: InboxTemplate?

    public init(template: InboxTemplate? = nil) {
        self.template = template
    }
}

/// The message's state. Read and archived are derived from the stored timestamps.
public struct InboxState: Hashable, Sendable {
    public let seenAt: Date?
    /// Nil means unread.
    public let readAt: Date?
    /// When the message was archived. Nil means it is not archived.
    public let dismissedAt: Date?
    /// Soft delete.
    public let deletedAt: Date?
    public let pinned: Bool

    public init(
        seenAt: Date? = nil,
        readAt: Date? = nil,
        dismissedAt: Date? = nil,
        deletedAt: Date? = nil,
        pinned: Bool = false
    ) {
        self.seenAt = seenAt
        self.readAt = readAt
        self.dismissedAt = dismissedAt
        self.deletedAt = deletedAt
        self.pinned = pinned
    }
}

public struct InboxConsent: Hashable, Sendable {
    public let subscriptionType: String?
    public let basis: InboxConsentBasis

    public init(subscriptionType: String? = nil, basis: InboxConsentBasis) {
        self.subscriptionType = subscriptionType
        self.basis = basis
    }
}

/// A message in the inbox. Its shape mirrors the server's envelope, so a field the server adds later, or a
/// value this release does not name, never costs the host the message.
public struct InboxMessage: Hashable, Sendable {
    /// Opaque. Stable for the life of the message.
    public let id: String
    public let createdAt: Date?
    public let expiresAt: Date?
    public let source: InboxSource
    public let classification: InboxClassification
    public let content: InboxContent
    public let presentation: InboxPresentation
    public let state: InboxState
    public let consent: InboxConsent
    /// When this device first stored the message. Not part of the server's envelope.
    public let receivedAt: Date
    /// The push's `_k` as JSON, with the device token removed. Click events draw their attribution fields
    /// from it. Not part of the public API.
    let attributionJSON: Data?

    public init(
        id: String,
        createdAt: Date? = nil,
        expiresAt: Date? = nil,
        source: InboxSource,
        classification: InboxClassification,
        content: InboxContent,
        presentation: InboxPresentation,
        state: InboxState,
        consent: InboxConsent,
        receivedAt: Date,
        attributionJSON: Data? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.source = source
        self.classification = classification
        self.content = content
        self.presentation = presentation
        self.state = state
        self.consent = consent
        self.receivedAt = receivedAt
        self.attributionJSON = attributionJSON
    }
}

/// A button on a message: its label and the action a tap reports.
struct InboxButton {
    let id: String
    let label: String
    let action: InboxAction
}

extension InboxMessage {
    /// The buttons on the message, in content order.
    var actionButtons: [InboxButton] {
        content.blocks.compactMap { block in
            guard case let .button(id, label, action) = block else { return nil }
            return InboxButton(id: id, label: label, action: action)
        }
    }

    /// The tap target for a tap on the message itself: its first message-level action, else open the app.
    var defaultAction: InboxAction {
        content.actions.first ?? InboxAction(id: "", type: .openApp, url: nil)
    }
}
