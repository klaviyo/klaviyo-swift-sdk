//
//  InboxMessage+Stored.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 11/4/26.
//

import Foundation
import KlaviyoInboxCore

/// Maps a stored message to the public model, so no stored type leaves the module.
extension InboxMessage {
    init(_ stored: StoredInboxMessage) {
        let envelope = stored.envelope
        self.init(
            id: stored.id,
            createdAt: envelope.createdAt,
            expiresAt: envelope.expiresAt,
            source: InboxSource(envelope.source),
            classification: InboxClassification(envelope.classification),
            content: InboxContent(envelope.content),
            presentation: InboxPresentation(template: envelope.presentation.template.map(InboxTemplate.init)),
            state: InboxState(
                seenAt: stored.state.seenAt,
                readAt: stored.state.readAt,
                dismissedAt: stored.state.dismissedAt,
                deletedAt: stored.state.deletedAt,
                pinned: stored.state.pinned
            ),
            consent: InboxConsent(
                subscriptionType: envelope.consent.subscriptionType,
                basis: InboxConsentBasis(rawValue: envelope.consent.basis)
            ),
            receivedAt: stored.receivedAt,
            attributionJSON: stored.payload.attribution
        )
    }
}

extension InboxMessage {
    /// Whether the message has been read. A convenience over ``InboxState/readAt``.
    public var isRead: Bool { state.readAt != nil }
    /// Whether the message has been archived. A convenience over ``InboxState/dismissedAt``.
    public var isArchived: Bool { state.dismissedAt != nil }
}

extension InboxSource {
    init(_ source: KlaviyoInboxCore.InboxEnvelope.Source) {
        self.init(
            channel: InboxChannel(rawValue: source.channel),
            mode: InboxSourceMode(rawValue: source.mode),
            flowID: source.flowID,
            campaignID: source.campaignID,
            flowMessageID: source.flowMessageID,
            sourceSendID: source.sourceSendID,
            dedupeKey: source.dedupeKey
        )
    }
}

extension InboxClassification {
    init(_ classification: KlaviyoInboxCore.InboxEnvelope.Classification) {
        self.init(
            type: InboxClassificationType(rawValue: classification.type),
            topic: classification.topic,
            priority: classification.priority,
            extras: classification.extras
        )
    }
}

extension InboxContent {
    init(_ content: KlaviyoInboxCore.InboxEnvelope.Content) {
        self.init(
            locale: content.locale,
            title: content.title,
            preview: content.preview,
            imageURL: content.imageURL,
            format: InboxContentFormat(rawValue: content.format),
            blocks: content.blocks.map(InboxBlock.init),
            detailURL: content.detailURL,
            actions: content.actions.map(InboxAction.init)
        )
    }
}

extension InboxBlock {
    init(_ block: KlaviyoInboxCore.InboxEnvelope.Block) {
        switch block {
        case let .text(text):
            self = .text(text)
        case let .image(url, alt):
            self = .image(url: url, alt: alt)
        case let .button(id, label, action):
            self = .button(id: id, label: label, action: InboxAction(action))
        case let .unknown(type, json):
            self = .unknown(type: type, json: json)
        }
    }
}

extension InboxAction {
    init(_ action: KlaviyoInboxCore.InboxEnvelope.Action) {
        self.init(
            id: action.id,
            type: InboxDestinationType(rawValue: action.type),
            url: action.url.flatMap(URL.init(string:))
        )
    }
}
