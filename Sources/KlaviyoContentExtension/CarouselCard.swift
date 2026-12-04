//
//  CarouselCard.swift
//

import Foundation
import KlaviyoSwiftExtension
import UserNotifications

/// A carousel card to display, joined to the image the NSE attached for it.
struct CarouselCard: Equatable {
    let definition: CarouselCardDefinition
    /// The attachment file for this card's image, or `nil` when the image failed in the NSE.
    /// A card without one still renders, with a placeholder, as on Android, so both platforms
    /// show the same cards and page dots.
    let imageURL: URL?

    var position: Int { definition.position }

    /// Parses the cards from a notification with the same rules as the NSE, so positions line up
    /// with the `card-<position>` attachment identifiers.
    ///
    /// - Returns: `nil` when the payload doesn't hold a valid carousel
    static func cards(from content: UNNotificationContent) -> [CarouselCard]? {
        let attachmentURLs = Dictionary(
            content.attachments.map { ($0.identifier, $0.url) },
            uniquingKeysWith: { first, _ in first }
        )
        return cards(from: content.userInfo, attachmentURLs: attachmentURLs)
    }

    /// - Parameters:
    ///   - userInfo: The notification payload
    ///   - attachmentURLs: Attachment file URLs keyed by attachment identifier
    static func cards(from userInfo: [AnyHashable: Any], attachmentURLs: [String: URL]) -> [CarouselCard]? {
        KlaviyoCarouselParser.parseCards(from: userInfo)?.map { definition in
            CarouselCard(
                definition: definition,
                imageURL: attachmentURLs[KlaviyoCarouselParser.attachmentIdentifierPrefix + String(definition.position)]
            )
        }
    }
}
