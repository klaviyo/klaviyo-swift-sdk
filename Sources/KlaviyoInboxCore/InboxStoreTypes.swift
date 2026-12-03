//
//  InboxStoreTypes.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 10/29/26.
//

import Foundation

/// A stored inbox message: the envelope plus the local bookkeeping the store owns.
package struct StoredInboxMessage: Equatable {
    /// The envelope's `id`.
    package var id: String
    /// The company the message is filed under, from the push's `_k.c` or the session's company for a
    /// server-fetched message.
    package var companyID: String
    package var payload: InboxStoredPayload
    /// The queryable copy of `payload.envelope.state`. The envelope in the blob is rewritten with it, so
    /// a stored message and its payload can never disagree.
    package var state: InboxEnvelope.State
    /// When this device first stored the message. Set once; read, archive and update never change it.
    package var receivedAt: Date
    /// When the message last changed on this device. Nil if it never has.
    package var updatedAt: Date?

    package var envelope: InboxEnvelope { payload.envelope }
    package var isRead: Bool { state.readAt != nil }
    package var isArchived: Bool { state.dismissedAt != nil }
    /// The query order: the message's own created time, else when this device received it.
    package var sortTime: Date { envelope.createdAt ?? receivedAt }

    package init(
        id: String,
        companyID: String,
        payload: InboxStoredPayload,
        state: InboxEnvelope.State? = nil,
        receivedAt: Date,
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.companyID = companyID
        self.payload = payload
        self.state = state ?? payload.envelope.state
        self.receivedAt = receivedAt
        self.updatedAt = updatedAt
    }
}

package enum InboxStoreError: Error {
    /// The App Group or the store could not be reached.
    case unavailable
    case underlying(Error)
}

/// The write path the app and the extension share. Never throws: any failure is `.failed`.
package protocol InboxCapturing {
    func capture(_ push: ParsedPush) async -> InboxCaptureResult
}
