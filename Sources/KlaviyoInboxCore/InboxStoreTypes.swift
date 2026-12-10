//
//  InboxStoreTypes.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 10/29/26.
//

import Foundation

/// How a stored message reached the inbox, as the raw strings the `delivery` column holds. The public
/// `InboxMessageDelivery` builds its values from these, so the two cannot drift apart.
package enum InboxDelivery {
    /// Captured on this device from a delivered push.
    package static let captured = "captured"
    package static let server = "server"
    package static let external = "external"
}

/// A stored inbox message: the record plus the local state the store owns.
package struct StoredInboxMessage: Equatable {
    /// The push's `tm`.
    package var id: String
    package var record: InboxRecord
    package var isRead: Bool
    package var isArchived: Bool
    /// Where the message came from, as stored: one of ``InboxDelivery``'s values.
    package var delivery: String
    /// When the message last changed (read or archive) on this device. Nil if it never has; a capture does not set it.
    package var updatedAt: Date?
    /// When the message expires, or nil if it never does. A captured push has one only when it carried a valid
    /// `expires_at`; the purge that acts on it is a separate change.
    package var expiresAt: Date?

    /// When the message was sent: the push's `_k.timestamp`.
    package var sentAt: Date { record.sentAt }

    package init(
        id: String,
        record: InboxRecord,
        isRead: Bool,
        isArchived: Bool,
        delivery: String,
        updatedAt: Date? = nil,
        expiresAt: Date? = nil
    ) {
        self.id = id
        self.record = record
        self.isRead = isRead
        self.isArchived = isArchived
        self.delivery = delivery
        self.updatedAt = updatedAt
        self.expiresAt = expiresAt
    }
}

package enum InboxStoreError: Error {
    /// The App Group or the store could not be reached.
    case unavailable
    case underlying(Error)
}

/// The write path the app and the extension share. Never throws: any failure is `.failed`.
package protocol InboxCapturing {
    func capture(_ record: InboxRecord, companyID: String) async -> InboxCaptureResult
}
