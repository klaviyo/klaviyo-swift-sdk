//
//  CarouselTapHandoff.swift
//
//  Klaviyo Swift SDK
//
//  Copyright (c) 2026 Klaviyo
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.
//

// NOTE: KlaviyoContentExtension carries the writing side of this handoff
// (Sources/KlaviyoContentExtension/CarouselTapHandoff.swift). The key and field names
// must match there.

import Foundation
import KlaviyoCore
import OSLog
import UserNotifications

/// A carousel card the user tapped in the notification content extension.
struct CarouselCardTap: Equatable {
    /// The card's 1-based index in `carousel_cards`, counted before invalid cards are dropped.
    let position: Int
    let title: String?
    let action: ActionType?
    let url: URL?

    /// The properties a card tap adds at the top level of `$opened_push`, mirroring the
    /// `Button *` properties. Absent values are left out rather than sent as null.
    var eventProperties: [String: Any] {
        var properties: [String: Any] = ["Card Position": position]
        properties["Card Title"] = title
        properties["Card Action"] = action?.displayName()
        properties["Card Link"] = url?.absoluteString
        return properties
    }
}

/// Reads the card tap the carousel content extension hands off through the App Group.
enum CarouselTapHandoff {
    static let keyPrefix = "com.klaviyo.carousel.tap."
    static let positionKey = "position"

    static func key(for requestIdentifier: String) -> String {
        keyPrefix + requestIdentifier
    }
}

extension UNNotificationResponse {
    /// Reads and deletes the carousel card tap handed off for this notification.
    ///
    /// Returns `nil` for anything other than a body tap on a Klaviyo push, when no handoff exists
    /// for this request, or when the position doesn't match a card in the payload. The handoff is
    /// deleted whenever it's present, so a stale entry can't attach to a later open.
    func consumeCarouselCardTap(from defaults: UserDefaults?) -> CarouselCardTap? {
        guard actionIdentifier == UNNotificationDefaultActionIdentifier,
              isKlaviyoNotification,
              let defaults else {
            return nil
        }

        let key = CarouselTapHandoff.key(for: notification.request.identifier)
        guard let handoff = defaults.dictionary(forKey: key) else { return nil }
        defaults.removeObject(forKey: key)

        guard let position = handoff[CarouselTapHandoff.positionKey] as? Int,
              let body = klaviyoProperties?["body"] as? [String: Any],
              // Cast entries one at a time, as the parser does: one invalid entry must not hide the
              // others, and positions count it, so indexing the raw array keeps them aligned.
              let cards = body["carousel_cards"] as? [Any],
              cards.indices.contains(position - 1),
              let card = cards[position - 1] as? [String: Any] else {
            return nil
        }

        return CarouselCardTap(
            position: position,
            title: nonBlank(card["title"]),
            action: (card["action"] as? String).flatMap(ActionType.init(rawValue:)),
            url: nonBlank(card["url"]).flatMap(URL.init(string:))
        )
    }
}

/// Blank strings count as no value, matching the NSE parser. Without this, a whitespace-only `url`
/// on an `open_app` card (which the parser accepts) would be percent-encoded into `Card Link`.
private func nonBlank(_ value: Any?) -> String? {
    guard let string = value as? String,
          !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    return string
}

extension KlaviyoSDK {
    func consumeCarouselCardTap(_ notificationResponse: UNNotificationResponse) -> CarouselCardTap? {
        notificationResponse.consumeCarouselCardTap(from: klaviyoSwiftEnvironment.appGroupUserDefaults())
    }

    /// Opens a tapped carousel card's own link. The notification's top-level `url` / `web_url`
    /// is not used, and an `open_app` card opens nothing beyond the app.
    ///
    /// As with a body tap, a deep link goes to `deepLinkHandler` when one is given, and an
    /// `open_url` link always goes through the allowlisted external URL opener.
    /// Tracks `$opened_push` with the tapped card's properties, then opens the card's link.
    func handleCarouselCardTap(
        _ cardTap: CarouselCardTap,
        properties: [String: Any],
        deepLinkHandler: ((URL) -> Void)?
    ) {
        create(event: Event(
            name: ._openedPush,
            properties: properties.merging(cardTap.eventProperties) { _, card in card },
            priority: .high
        ))
        openCarouselCardLink(cardTap, deepLinkHandler: deepLinkHandler)
    }

    func openCarouselCardLink(_ cardTap: CarouselCardTap, deepLinkHandler: ((URL) -> Void)?) {
        guard let url = cardTap.url else { return }
        switch cardTap.action {
        case .deepLink:
            if let deepLinkHandler {
                Task { @MainActor in deepLinkHandler(url) }
            } else {
                Task { @MainActor in await DeepLinkManager.openDeepLink(url) }
            }
        case .openUrl:
            guard url.hasAllowedOpenUrlScheme else {
                if #available(iOS 14.0, *) {
                    Logger.notifications.warning("Carousel card open_url scheme not in the allowed list; ignoring.")
                }
                return
            }
            Task { @MainActor in await DeepLinkManager.openExternalURL(url) }
        case .openApp, .none:
            break
        }
    }
}
