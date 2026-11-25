//
//  CarouselFixtures.swift
//

import Foundation

/// Shared carousel payloads for the content extension tests.
enum CarouselFixtures {
    static let cards: [[String: Any]] = [
        ["image_url": "https://cdn.example.com/1.jpg", "title": "Card 1", "action": "open_app"],
        ["image_url": "https://cdn.example.com/2.jpg", "description": "Second", "action": "deep_link",
         "url": "myapp://card/2"],
        ["image_url": "https://cdn.example.com/3.jpg", "action": "open_url", "url": "https://example.com/3"]
    ]

    static let buttons: [[String: Any]] = [
        ["id": "com.klaviyo.test.shop", "label": "Shop", "action": "deep_link", "url": "myapp://shop"]
    ]

    static func userInfo(cards: [[String: Any]] = cards, buttons: [[String: Any]] = buttons) -> [AnyHashable: Any] {
        ["body": ["_k": ["tm": "test"], "carousel_cards": cards, "action_buttons": buttons]]
    }

    /// Fake attachment URLs named like the NSE's, `card-<position>`.
    static func attachments(positions: [Int]) -> [String: URL] {
        Dictionary(uniqueKeysWithValues: positions.map { position in
            ("card-\(position)", URL(fileURLWithPath: "/tmp/card-\(position).jpg"))
        })
    }
}
