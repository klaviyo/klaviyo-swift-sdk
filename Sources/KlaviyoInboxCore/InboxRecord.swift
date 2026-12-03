//
//  InboxRecord.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 10/8/26.
//

import Foundation
import KlaviyoFoundation

/// The stored payload blob: the envelope verbatim, plus the push-only details the envelope has no field
/// for and the `_k` attribution clicks read. Nothing here is part of the public model.
package struct InboxStoredPayload: Equatable, Codable {
    package var envelope: InboxEnvelope
    /// The captured push's `_k`, with the device push token removed. Nil for a server-fetched message.
    package var attribution: Data?
    package var extras: InboxPushExtras

    package init(envelope: InboxEnvelope, attribution: Data? = nil, extras: InboxPushExtras = InboxPushExtras()) {
        self.envelope = envelope
        self.attribution = attribution
        self.extras = extras
    }

    /// Dates are written as epoch seconds, the shape `InboxEnvelope` reads back as well as ISO 8601.
    package func encoded() throws -> Data {
        try InboxEnvelope.encoder.encode(self)
    }

    package static func decoded(from data: Data) throws -> InboxStoredPayload {
        try InboxEnvelope.decoder.decode(InboxStoredPayload.self, from: data)
    }
}
