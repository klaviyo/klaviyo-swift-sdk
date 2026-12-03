//
//  InboxEnvelopeContent.swift
//  klaviyo-swift-sdk
//

import Foundation

/// A message's content: what to show, and the blocks and actions that make it up.
extension InboxEnvelope {
    package struct Content: Equatable, Codable {
        package var locale: String?
        package var title: String
        package var preview: String?
        package var imageURL: URL?
        package var format: String
        package var blocks: [Block]
        package var detailURL: URL?
        /// Message-level default tap actions. Button labels live on button blocks.
        package var actions: [Action]

        package init(
            locale: String? = nil,
            title: String,
            preview: String? = nil,
            imageURL: URL? = nil,
            format: String = "blocks",
            blocks: [Block] = [],
            detailURL: URL? = nil,
            actions: [Action] = []
        ) {
            self.locale = locale
            self.title = title
            self.preview = preview
            self.imageURL = imageURL
            self.format = format
            self.blocks = blocks
            self.detailURL = detailURL
            self.actions = actions
        }

        package init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: ContentCodingKeys.self)
            locale = try? container.decodeIfPresent(String.self, forKey: .locale)
            title = (try? container.decodeIfPresent(String.self, forKey: .title)) ?? ""
            preview = try? container.decodeIfPresent(String.self, forKey: .preview)
            imageURL = InboxEnvelope.url(container, .imageURL) ?? InboxEnvelope.url(container, .imageUrlSnake)
            format = (try? container.decodeIfPresent(String.self, forKey: .format)) ?? "blocks"
            // Element-wise, so one block this build cannot read never drops its neighbours.
            blocks = ((try? container.decodeIfPresent([InboxJSONValue].self, forKey: .blocks)) ?? [])
                .map(Block.init(json:))
            detailURL = InboxEnvelope.url(container, .detailURL) ?? InboxEnvelope.url(container, .detailUrlSnake)
            actions = (try? container.decodeIfPresent([Action].self, forKey: .actions)) ?? []
        }

        package func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: ContentCodingKeys.self)
            try container.encodeIfPresent(locale, forKey: .locale)
            try container.encode(title, forKey: .title)
            try container.encodeIfPresent(preview, forKey: .preview)
            try container.encodeIfPresent(imageURL?.absoluteString, forKey: .imageURL)
            try container.encode(format, forKey: .format)
            try container.encode(blocks, forKey: .blocks)
            try container.encodeIfPresent(detailURL?.absoluteString, forKey: .detailURL)
            try container.encode(actions, forKey: .actions)
        }
    }

    /// One piece of message content. A block type this build does not know is kept whole, so a host,
    /// or a later release, can still read it.
    package enum Block: Equatable, Codable {
        case text(String)
        case image(url: URL?, alt: String?)
        case button(id: String, label: String, action: Action)
        case unknown(type: String, json: Data)

        /// Never throws: a block that is not an object, or whose type this build does not know, becomes
        /// `.unknown` with its raw JSON kept.
        package init(json: InboxJSONValue) {
            let raw = (try? JSONEncoder().encode(json)) ?? Data()
            guard case let .object(members) = json else {
                self = .unknown(type: "", json: raw)
                return
            }
            let type = members["type"]?.stringValue ?? ""
            switch type {
            case "text":
                guard let text = members["text"]?.stringValue else {
                    self = .unknown(type: type, json: raw)
                    return
                }
                self = .text(text)
            case "image":
                let url = members["url"]?.stringValue.flatMap(URL.init(string:))
                self = .image(url: url, alt: members["alt"]?.stringValue)
            case "button":
                guard let id = members["id"]?.stringValue, let label = members["label"]?.stringValue else {
                    self = .unknown(type: type, json: raw)
                    return
                }
                self = .button(id: id, label: label, action: Action(json: members["action"]))
            default:
                self = .unknown(type: type, json: raw)
            }
        }

        package init(from decoder: Decoder) throws {
            self = Block(json: (try? decoder.singleValueContainer().decode(InboxJSONValue.self)) ?? .null)
        }

        package func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case let .text(text):
                try container.encode(InboxJSONValue.object(["type": .string("text"), "text": .string(text)]))
            case let .image(url, alt):
                var members: [String: InboxJSONValue] = ["type": .string("image")]
                if let url { members["url"] = .string(url.absoluteString) }
                if let alt { members["alt"] = .string(alt) }
                try container.encode(InboxJSONValue.object(members))
            case let .button(id, label, action):
                try container.encode(InboxJSONValue.object([
                    "type": .string("button"),
                    "id": .string(id),
                    "label": .string(label),
                    "action": action.jsonValue
                ]))
            case let .unknown(_, json):
                try container.encode((try? JSONDecoder().decode(InboxJSONValue.self, from: json)) ?? .null)
            }
        }
    }

    /// A tap target: a message-level action or a button block's action.
    package struct Action: Equatable, Codable {
        package var id: String
        package var type: String
        package var url: String?

        package init(id: String = "", type: String = "open_app", url: String? = nil) {
            self.id = id
            self.type = type
            self.url = url
        }

        package init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: ActionCodingKeys.self)
            id = (try? container.decodeIfPresent(String.self, forKey: .id)) ?? ""
            type = (try? container.decodeIfPresent(String.self, forKey: .type)) ?? "open_app"
            url = try? container.decodeIfPresent(String.self, forKey: .url)
        }

        /// Never throws, so a malformed action never drops its block or message.
        init(json: InboxJSONValue?) {
            guard case let .object(members)? = json else {
                self.init()
                return
            }
            self.init(
                id: members["id"]?.stringValue ?? "",
                type: members["type"]?.stringValue ?? "open_app",
                url: members["url"]?.stringValue
            )
        }

        var jsonValue: InboxJSONValue {
            var members: [String: InboxJSONValue] = ["type": .string(type)]
            if !id.isEmpty { members["id"] = .string(id) }
            if let url { members["url"] = .string(url) }
            return .object(members)
        }
    }
}

// The content's wire names, at file scope so each type nests no deeper than one level.
enum ContentCodingKeys: String, CodingKey {
    case locale, title, preview, format, blocks, actions
    case imageURL = "image_url"
    case imageUrlSnake = "imageUrl"
    case detailURL = "detail_url"
    case detailUrlSnake = "detailUrl"
}

enum ActionCodingKeys: String, CodingKey {
    case id, type, url
}
