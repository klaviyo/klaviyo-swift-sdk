//
//  InboxServerFixtures.swift
//  klaviyo-swift-sdk
//

import Foundation
import KlaviyoInboxCore

/// JSON:API pages in the server's inbox format, one per shape the model must handle. The same
/// `inbox-server-page.json` file is bundled with the example app, so what the tests pin is what the
/// sample loads.
package enum InboxServerFixtures {
    package static let fileName = "inbox-server-page.json"

    /// The page every shape appears on, as JSON. `links.next` is null: this is one page.
    package static let page: String = """
    {
      "data": [
        {
          "type": "inbox-message",
          "id": "push-derived-1",
          "attributes": {
            "created_at": "2026-11-01T10:00:00Z",
            "expires_at": "2027-01-01T00:00:00Z",
            "source": {"channel": "push", "mode": "derived", "source_send_id": "push-derived-1", "dedupe_key": "tm-push-1"},
            "classification": {"type": "promotional", "topic": "sale", "priority": 5, "extras": {"segment": "vip"}},
            "content": {
              "locale": "en-US",
              "title": "Flash sale",
              "preview": "Everything 30% off today",
              "image_url": "https://cdn.example.com/flash.png",
              "format": "blocks",
              "blocks": [{"type": "text", "text": "Everything 30% off today"}]
            },
            "presentation": {"template": "card"},
            "state": {"read_at": null, "dismissed_at": null, "pinned": false},
            "consent": {"subscription_type": "email", "basis": "source_channel_consent"}
          }
        },
        {
          "type": "inbox-message",
          "id": "email-derived-1",
          "attributes": {
            "created_at": "2026-11-02T10:00:00Z",
            "source": {"channel": "email", "mode": "derived", "campaign_id": "camp-1"},
            "classification": {"type": "transactional"},
            "content": {
              "title": "Your order shipped",
              "preview": "Track your package",
              "format": "link_out",
              "detail_url": "https://example.com/orders/1"
            },
            "state": {"read_at": "2026-11-02T11:00:00Z"},
            "consent": {"basis": "source_channel_consent"}
          }
        },
        {
          "type": "inbox-message",
          "id": "sms-derived-1",
          "attributes": {
            "created_at": "2026-11-03T10:00:00Z",
            "source": {"channel": "sms", "mode": "derived", "flow_id": "flow-9"},
            "classification": {"type": "account"},
            "content": {"title": "Verify your number", "preview": "Code 123456", "format": "html_hosted",
                        "detail_url": "https://example.com/verify"},
            "consent": {"basis": "source_channel_consent"}
          }
        },
        {
          "type": "inbox-message",
          "id": "native-blocks-1",
          "attributes": {
            "created_at": "2026-11-04T10:00:00Z",
            "source": {"channel": "native", "mode": "native"},
            "classification": {"type": "system", "priority": -1},
            "content": {
              "title": "What's new",
              "format": "blocks",
              "blocks": [
                {"type": "text", "text": "Version 5.7 is here."},
                {"type": "image", "url": "https://cdn.example.com/whats-new.png", "alt": "What's new"},
                {"type": "button", "id": "b1", "label": "See details",
                 "action": {"type": "deep_link", "url": "myapp://whats-new"}}
              ],
              "actions": [{"id": "open", "type": "open_app"}]
            },
            "presentation": {"template": "banner"},
            "state": {"pinned": true},
            "consent": {"basis": "transactional"}
          }
        },
        {
          "type": "inbox-message",
          "id": "unknown-channel-1",
          "attributes": {
            "created_at": "2026-11-05T10:00:00Z",
            "source": {"channel": "carrier_pigeon", "mode": "native"},
            "classification": {"type": "promotional"},
            "content": {
              "title": "Arriving by bird",
              "format": "blocks",
              "blocks": [
                {"type": "text", "text": "Message delivered."},
                {"type": "carousel", "slides": [{"image_url": "https://cdn.example.com/1.png"}]}
              ]
            },
            "consent": {"basis": "inbox_optin"}
          }
        },
        {
          "type": "inbox-message",
          "id": "missing-title-1",
          "attributes": {
            "created_at": "2026-11-06T10:00:00Z",
            "source": {"channel": "push", "mode": "derived"},
            "classification": {"type": "promotional"},
            "content": {"format": "blocks", "blocks": []},
            "consent": {"basis": "source_channel_consent"}
          }
        }
      ],
      "links": {"next": null}
    }
    """

    /// A two-page server: the first page points at the second through `links.next`.
    package static func pagedJSON() -> [String] {
        let first = """
        {"data": [{"type": "inbox-message", "id": "page-1",
                   "attributes": {"created_at": "2026-11-01T10:00:00Z", "content": {"title": "First"}}}],
         "links": {"next": "https://api.example.com/inbox?page[cursor]=1"}}
        """
        let second = """
        {"data": [{"type": "inbox-message", "id": "page-2",
                   "attributes": {"created_at": "2026-11-02T10:00:00Z", "content": {"title": "Second"}}}],
         "links": {"next": null}}
        """
        return [first, second]
    }

    /// The page the example app loads, written beside this file so the sample can bundle it.
    package static func writePageFile(to url: URL) throws {
        try Data(page.utf8).write(to: url)
    }
}
