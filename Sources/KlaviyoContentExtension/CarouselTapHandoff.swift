//
//  CarouselTapHandoff.swift
//

// NOTE: KlaviyoSwift carries the reading side of this handoff
// (Sources/KlaviyoSwift/PushNotifications/CarouselTapHandoff.swift). This copy exists because
// KlaviyoContentExtension cannot depend on KlaviyoSwift or KlaviyoCore (extension sandbox
// restriction). The key and field names must match there.

import Foundation

/// The content extension's half of the card-tap handoff.
///
/// A content extension can't open the app at a link itself, so a card tap records the card's
/// position in the App Group and opens the app as a body tap. KlaviyoSwift reads and deletes the
/// entry in `handle(notificationResponse:)` and opens that card's link.
enum CarouselTapHandoff {
    static let keyPrefix = "com.klaviyo.carousel.tap."
    static let positionKey = "position"
    static let timestampKey = "ts"

    static func key(for requestIdentifier: String) -> String {
        keyPrefix + requestIdentifier
    }

    /// Records the tapped card, keyed by the notification's request identifier.
    static func write(
        position: Int,
        requestIdentifier: String,
        defaults: UserDefaults,
        now: Date = Date()
    ) {
        defaults.set(
            [positionKey: position, timestampKey: now.timeIntervalSince1970],
            forKey: key(for: requestIdentifier)
        )
    }
}
