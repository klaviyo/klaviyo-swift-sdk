//
//  InboxEnvelope.swift
//  klaviyo-swift-sdk
//

import Foundation
import KlaviyoFoundation

/// One inbox message, shaped the way the server's schema defines it. This is the single stored shape:
/// a message captured from a push is mapped into it, and a message fetched from the server is decoded
/// into it. Enum-like values are kept as strings so a value this build does not know, such as a
/// channel `carrier_pigeon`, survives without dropping the message.
package struct InboxEnvelope: Equatable, Codable {
    package var id: String
    package var createdAt: Date?
    package var expiresAt: Date?
    package var source: Source
    package var classification: Classification
    package var content: Content
    package var presentation: Presentation
    package var state: State
    package var consent: Consent

    package init(
        id: String,
        createdAt: Date? = nil,
        expiresAt: Date? = nil,
        source: Source = Source(),
        classification: Classification = Classification(),
        content: Content,
        presentation: Presentation = Presentation(),
        state: State = State(),
        consent: Consent = Consent()
    ) {
        self.id = id
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.source = source
        self.classification = classification
        self.content = content
        self.presentation = presentation
        self.state = state
        self.consent = consent
    }

    /// The schema's string values this build names. Anything else is carried through untouched.
    package enum Value {
        package static let push = "push"
        package static let derived = "derived"
        package static let native = "native"
        package static let promotional = "promotional"
        package static let blocks = "blocks"
        package static let sourceChannelConsent = "source_channel_consent"
        package static let openApp = "open_app"
        package static let deepLink = "deep_link"
        package static let openUrl = "open_url"
    }

    // MARK: - Source

    package struct Source: Equatable, Codable {
        package var channel: String
        package var mode: String
        package var flowID: String?
        package var campaignID: String?
        package var flowMessageID: String?
        package var sourceSendID: String?
        /// Collapses a captured push and the server's copy of the same send onto one row.
        package var dedupeKey: String?

        package init(
            channel: String = "api",
            mode: String = "native",
            flowID: String? = nil,
            campaignID: String? = nil,
            flowMessageID: String? = nil,
            sourceSendID: String? = nil,
            dedupeKey: String? = nil
        ) {
            self.channel = channel
            self.mode = mode
            self.flowID = flowID
            self.campaignID = campaignID
            self.flowMessageID = flowMessageID
            self.sourceSendID = sourceSendID
            self.dedupeKey = dedupeKey
        }

        package init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: SourceCodingKeys.self)
            channel = (try? container.decodeIfPresent(String.self, forKey: .channel)) ?? "api"
            mode = (try? container.decodeIfPresent(String.self, forKey: .mode)) ?? "native"
            flowID = try? container.decodeIfPresent(String.self, forKey: .flowID)
            campaignID = try? container.decodeIfPresent(String.self, forKey: .campaignID)
            flowMessageID = try? container.decodeIfPresent(String.self, forKey: .flowMessageID)
            sourceSendID = try? container.decodeIfPresent(String.self, forKey: .sourceSendID)
            dedupeKey = try? container.decodeIfPresent(String.self, forKey: .dedupeKey)
        }

        package func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: SourceCodingKeys.self)
            try container.encode(channel, forKey: .channel)
            try container.encode(mode, forKey: .mode)
            try container.encodeIfPresent(flowID, forKey: .flowID)
            try container.encodeIfPresent(campaignID, forKey: .campaignID)
            try container.encodeIfPresent(flowMessageID, forKey: .flowMessageID)
            try container.encodeIfPresent(sourceSendID, forKey: .sourceSendID)
            try container.encodeIfPresent(dedupeKey, forKey: .dedupeKey)
        }
    }

    // MARK: - Classification

    package struct Classification: Equatable, Codable {
        package var type: String
        package var topic: String?
        /// Sort weight; higher sorts first within the same created time.
        package var priority: Int?
        /// Free-form key/value pairs, values rendered as strings.
        package var extras: [String: String]

        package init(
            type: String = "promotional",
            topic: String? = nil,
            priority: Int? = nil,
            extras: [String: String] = [:]
        ) {
            self.type = type
            self.topic = topic
            self.priority = priority
            self.extras = extras
        }

        package init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: ClassificationCodingKeys.self)
            type = (try? container.decodeIfPresent(String.self, forKey: .type)) ?? "promotional"
            topic = try? container.decodeIfPresent(String.self, forKey: .topic)
            priority = try? container.decodeIfPresent(Int.self, forKey: .priority)
            extras = InboxEnvelope.stringDictionary(container, .extras)
        }

        package func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: ClassificationCodingKeys.self)
            try container.encode(type, forKey: .type)
            try container.encodeIfPresent(topic, forKey: .topic)
            try container.encodeIfPresent(priority, forKey: .priority)
            try container.encode(extras, forKey: .extras)
        }
    }

    // MARK: - Presentation, state, consent

    package struct Presentation: Equatable, Codable {
        /// A hint only: `card`, `list_item`, `banner`, or a value this build does not know.
        package var template: String?

        package init(template: String? = nil) {
            self.template = template
        }

        package init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: PresentationCodingKeys.self)
            template = try? container.decodeIfPresent(String.self, forKey: .template)
        }

        package func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: PresentationCodingKeys.self)
            try container.encodeIfPresent(template, forKey: .template)
        }
    }

    package struct State: Equatable, Codable {
        package var seenAt: Date?
        /// Nil means unread.
        package var readAt: Date?
        package var dismissedAt: Date?
        /// Soft delete.
        package var deletedAt: Date?
        package var pinned: Bool

        package init(
            seenAt: Date? = nil,
            readAt: Date? = nil,
            dismissedAt: Date? = nil,
            deletedAt: Date? = nil,
            pinned: Bool = false
        ) {
            self.seenAt = seenAt
            self.readAt = readAt
            self.dismissedAt = dismissedAt
            self.deletedAt = deletedAt
            self.pinned = pinned
        }

        package init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: StateCodingKeys.self)
            seenAt = InboxEnvelope.date(container, .seenAt)
            readAt = InboxEnvelope.date(container, .readAt)
            dismissedAt = InboxEnvelope.date(container, .dismissedAt)
            deletedAt = InboxEnvelope.date(container, .deletedAt)
            pinned = (try? container.decodeIfPresent(Bool.self, forKey: .pinned)) ?? false
        }

        package func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: StateCodingKeys.self)
            try container.encodeIfPresent(seenAt, forKey: .seenAt)
            try container.encodeIfPresent(readAt, forKey: .readAt)
            try container.encodeIfPresent(dismissedAt, forKey: .dismissedAt)
            try container.encodeIfPresent(deletedAt, forKey: .deletedAt)
            try container.encode(pinned, forKey: .pinned)
        }
    }

    package struct Consent: Equatable, Codable {
        package var subscriptionType: String?
        package var basis: String

        package init(subscriptionType: String? = nil, basis: String = "inbox_optin") {
            self.subscriptionType = subscriptionType
            self.basis = basis
        }

        package init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: ConsentCodingKeys.self)
            subscriptionType = try? container.decodeIfPresent(String.self, forKey: .subscriptionType)
            basis = (try? container.decodeIfPresent(String.self, forKey: .basis)) ?? "inbox_optin"
        }

        package func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: ConsentCodingKeys.self)
            try container.encodeIfPresent(subscriptionType, forKey: .subscriptionType)
            try container.encode(basis, forKey: .basis)
        }
    }
}

// MARK: - Decoding

package enum InboxEnvelopeError: Error, Equatable {
    case missingID
    case missingTitle
}

package extension InboxEnvelope {
    /// Decodes one envelope. Only a message with no `id` or no `content.title` fails: a message without
    /// either is not showable, and the caller skips and logs it. Everything else is lenient.
    init(json: Data) throws {
        let envelope = try Self.decoder.decode(InboxEnvelope.self, from: json)
        guard !envelope.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw InboxEnvelopeError.missingID
        }
        guard !envelope.content.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw InboxEnvelopeError.missingTitle
        }
        self = envelope
    }

    /// Dates are written as epoch seconds and read as ISO 8601 strings or epoch seconds, so a payload
    /// either side wrote round-trips.
    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }()

    func encoded() throws -> Data {
        try Self.encoder.encode(self)
    }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: EnvelopeCodingKeys.self)
        id = (try? container.decodeIfPresent(String.self, forKey: .id)) ?? ""
        createdAt = Self.date(container, .createdAt)
        expiresAt = Self.date(container, .expiresAt)
        source = (try? container.decodeIfPresent(Source.self, forKey: .source)) ?? Source()
        classification = (try? container.decodeIfPresent(Classification.self, forKey: .classification))
            ?? Classification()
        content = (try? container.decodeIfPresent(Content.self, forKey: .content)) ?? Content(title: "")
        presentation = (try? container.decodeIfPresent(Presentation.self, forKey: .presentation))
            ?? Presentation()
        state = (try? container.decodeIfPresent(State.self, forKey: .state)) ?? State()
        consent = (try? container.decodeIfPresent(Consent.self, forKey: .consent)) ?? Consent()
    }

    package func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: EnvelopeCodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encodeIfPresent(createdAt, forKey: .createdAt)
        try container.encodeIfPresent(expiresAt, forKey: .expiresAt)
        try container.encode(source, forKey: .source)
        try container.encode(classification, forKey: .classification)
        try container.encode(content, forKey: .content)
        try container.encode(presentation, forKey: .presentation)
        try container.encode(state, forKey: .state)
        try container.encode(consent, forKey: .consent)
    }

    // MARK: - Lenient value helpers

    static func date<Key: CodingKey>(_ container: KeyedDecodingContainer<Key>, _ key: Key) -> Date? {
        if let string = try? container.decodeIfPresent(String.self, forKey: key) {
            return Date(iso8601: string)
        }
        if let seconds = try? container.decodeIfPresent(Double.self, forKey: key) {
            return Date(timeIntervalSince1970: seconds)
        }
        return nil
    }

    static func url<Key: CodingKey>(_ container: KeyedDecodingContainer<Key>, _ key: Key) -> URL? {
        guard let string = try? container.decodeIfPresent(String.self, forKey: key) else { return nil }
        return URL(string: string)
    }

    static func stringDictionary<Key: CodingKey>(
        _ container: KeyedDecodingContainer<Key>,
        _ key: Key
    ) -> [String: String] {
        guard let object = try? container.decodeIfPresent([String: InboxJSONValue].self, forKey: key) else {
            return [:]
        }
        return object.compactMapValues(\.stringValue)
    }
}

// The envelope's wire names, at file scope so each type nests no deeper than one level.
enum EnvelopeCodingKeys: String, CodingKey {
    case id, source, classification, content, presentation, state, consent
    case createdAt = "created_at"
    case expiresAt = "expires_at"
}

enum SourceCodingKeys: String, CodingKey {
    case channel, mode
    case flowID = "flow_id"
    case campaignID = "campaign_id"
    case flowMessageID = "flow_message_id"
    case sourceSendID = "source_send_id"
    case dedupeKey = "dedupe_key"
}

enum ClassificationCodingKeys: String, CodingKey {
    case type, topic, priority, extras
}

enum PresentationCodingKeys: String, CodingKey {
    case template
}

enum StateCodingKeys: String, CodingKey {
    case pinned
    case seenAt = "seen_at"
    case readAt = "read_at"
    case dismissedAt = "dismissed_at"
    case deletedAt = "deleted_at"
}

enum ConsentCodingKeys: String, CodingKey {
    case basis
    case subscriptionType = "subscription_type"
}

/// A coding key built from a string, for JSON whose keys are not known ahead of time.
package struct AnyKey: CodingKey {
    package var stringValue: String
    package var intValue: Int?

    package init(_ stringValue: String) { self.stringValue = stringValue }
    package init?(stringValue: String) { self.stringValue = stringValue }
    package init?(intValue: Int) { self.intValue = intValue; stringValue = "\(intValue)" }
}

/// Any JSON value, kept exactly as it arrived. Used to preserve a block type this build does not know.
package enum InboxJSONValue: Equatable, Codable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case null
    case array([InboxJSONValue])
    case object([String: InboxJSONValue])

    package init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([InboxJSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: InboxJSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    package func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .string(value): try container.encode(value)
        case let .number(value): try container.encode(value)
        case let .bool(value): try container.encode(value)
        case .null: try container.encodeNil()
        case let .array(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        }
    }

    /// A string for scalar values, nil for null, arrays and objects.
    package var stringValue: String? {
        switch self {
        case let .string(value): return value
        case let .number(value):
            return value.rounded() == value ? String(Int(value)) : String(value)
        case let .bool(value): return String(value)
        case .null, .array, .object: return nil
        }
    }
}
