//
//  InboxPayloadFixtures.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 10/8/26.
//

import Foundation

/// Payloads as JSON, read with `JSONSerialization` so nested values bridge to `NSDictionary`,
/// `NSArray` and `NSNumber` the way APNs delivers them.
package enum InboxPayloadFixtures {
    package static let transmissionID = "01KV8CN3SH8N7MM5ZYNX40QCFH"
    package static let companyID = "AbC123"
    package static let timestamp = "2026-10-08T12:00:00Z"

    /// Every field the parser reads, including an unknown action type among the buttons, which the parser drops.
    package static let full = """
    {
      "aps": {
        "alert": {"title": "Sale", "body": "50% off"},
        "badge": 3,
        "mutable-content": 1,
        "content-available": 0,
        "sound": "default"
      },
      "body": {
        "_k": {
          "tm": "\(transmissionID)",
          "c": "\(companyID)",
          "timestamp": "\(timestamp)",
          "pt": "device-token",
          "$flow": "F1"
        },
        "action_buttons": [
          {"id": "a1", "action": "deep_link", "label": "Shop", "url": "myapp://sale"},
          {"id": "a2", "action": "snooze", "label": "Later"},
          {"id": "a3", "action": "open_url", "label": "Web", "url": "https://example.com"}
        ]
      },
      "send_to_inbox": true,
      "url": "myapp://home",
      "web_url": "https://example.com/home",
      "rich-media": "https://example.com/i.png",
      "rich-media-type": "png",
      "key_value_pairs": {"k1": "v1", "n": 2},
      "badge_config": "set_count",
      "badge_value": 5,
      "notification_count": 7,
      "priority": "10"
    }
    """

    package static func userInfo(_ json: String) -> [AnyHashable: Any] {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            preconditionFailure("Invalid fixture JSON: \(json)")
        }
        return object
    }

    /// A body for payloads that need to be storable but don't care what it says.
    private static let defaultText = #""aps": {"alert": {"title": "Title", "body": "Body"}}"#

    /// A Klaviyo payload with `tm`, `c`, `timestamp`, `send_to_inbox: true` and a default title and body,
    /// plus extra top-level JSON members (for example `"url": "x"`). A push needs text to be stored, so
    /// the default is dropped when `members` brings its own `aps`. Use `minimalWithoutText` for no text.
    package static func minimal(_ members: String = "") -> String {
        let withText = members.contains(#""aps""#) ? members : [defaultText, members].filter { !$0.isEmpty }.joined(separator: ", ")
        return minimalWithoutText(withText)
    }

    /// Like `minimal`, but with no title and no body unless `members` adds them.
    package static func minimalWithoutText(_ members: String = "") -> String {
        let extra = members.isEmpty ? "" : ", \(members)"
        let metadata = #""tm": "\#(transmissionID)", "c": "\#(companyID)", "timestamp": "\#(timestamp)""#
        return #"{"body": {"_k": {\#(metadata)}}, "send_to_inbox": true\#(extra)}"#
    }

    /// The same payload as `minimal`, with `send_to_inbox` set to the given raw JSON value, or
    /// omitted when `nil`.
    package static func minimal(sendToInbox: String?) -> String {
        let metadata = #""tm": "\#(transmissionID)", "c": "\#(companyID)", "timestamp": "\#(timestamp)""#
        let flag = sendToInbox.map { #", "send_to_inbox": \#($0)"# } ?? ""
        return #"{"body": {"_k": {\#(metadata)}}, \#(defaultText)\#(flag)}"#
    }
}
