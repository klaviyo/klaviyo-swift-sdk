//
//  InboxClickEventTests.swift
//  klaviyo-swift-sdk
//

@testable import KlaviyoInbox
import Foundation
import KlaviyoCore
import KlaviyoInboxTestSupport
#if canImport(Testing)
import Testing

@Suite
struct InboxClickEventTests {
    private func action(_ type: InboxDestinationType, _ url: String?) -> InboxAction {
        InboxAction(id: "", type: type, url: url.flatMap { URL(string: $0) })
    }

    private static let attribution = Data(
        #"{"tm":"tm-7","$message":"msg-1","Message Type":"campaign","Message Name":"BF Sale","c":"Abc123"}"#.utf8
    )

    /// A message with one message-level action and three buttons, the shape a push-derived envelope has.
    private func message(
        id: String = "tm-7",
        defaultAction: InboxAction? = nil,
        actions: [InboxAction]? = nil,
        attributionJSON: Data? = InboxClickEventTests.attribution
    ) -> InboxMessage {
        let actions = actions ?? [
            InboxAction(id: "shop", type: .deepLink, url: URL(string: "myapp://shop")),
            InboxAction(id: "site", type: .openUrl, url: URL(string: "https://a.com")),
            InboxAction(id: "open", type: .openApp, url: nil)
        ]
        let labels = ["Shop now", "Visit", "Open"]
        return InboxMessage(
            id: id,
            source: InboxSource(
                channel: .push,
                mode: .derived,
                flowID: nil,
                campaignID: nil,
                flowMessageID: nil,
                sourceSendID: id,
                dedupeKey: id
            ),
            classification: InboxClassification(type: .promotional, topic: nil, priority: nil, extras: [:]),
            content: InboxContent(
                title: "Sale",
                blocks: zip(actions, labels).map { action, label in
                    .button(id: action.id, label: label, action: action)
                },
                actions: [defaultAction ?? action(.deepLink, "myapp://sale")]
            ),
            presentation: InboxPresentation(template: nil),
            state: InboxState(seenAt: nil, readAt: nil, dismissedAt: nil, deletedAt: nil, pinned: false),
            consent: InboxConsent(subscriptionType: nil, basis: .sourceChannelConsent),
            receivedAt: Date(),
            attributionJSON: attributionJSON
        )
    }

    private func button(_ id: String, in message: InboxMessage) -> InboxAction {
        message.actionButtons.first { $0.id == id }?.action ?? message.defaultAction
    }

    private func make(
        _ message: InboxMessage,
        action: InboxAction? = nil,
        properties: [String: Any] = [:]
    ) -> Event? {
        InboxClickEvent.make(message: message, action: action, properties: properties)
    }

    private func property(_ event: Event?, _ key: String) -> String? {
        event?.properties[key] as? String
    }

    @Test
    func theMetricIsBrandedUnderTheKlaviyoService() throws {
        let event = try #require(make(message()))
        #expect(event.metric.name.value == "Clicked App Inbox Message")
        #expect(event.metric.service == "klaviyo")
        #expect(event.priority == .standard)
    }

    @Test
    func aBodyClickReportsTheDefaultAction() {
        let event = make(message())
        #expect(property(event, "Inbox Transmission ID") == "tm-7")
        #expect(property(event, "Action Type") == "deep_link")
        #expect(property(event, "Action URL") == "myapp://sale")
        #expect(property(event, "Button Label") == nil)
    }

    @Test
    func aButtonClickReportsTheButtonsActionAndLabel() {
        let message = message()
        let event = make(message, action: button("site", in: message))
        #expect(property(event, "Action Type") == "open_url")
        #expect(property(event, "Action URL") == "https://a.com")
        #expect(property(event, "Button Label") == "Visit")
    }

    @Test
    func anOpenAppButtonHasNoURL() {
        let message = message()
        let event = make(message, action: button("open", in: message))
        #expect(property(event, "Action Type") == "open_app")
        #expect(property(event, "Action URL") == nil)
        #expect(property(event, "Button Label") == "Open")
    }

    @Test
    func anUnknownDestinationTypeIsReportedAsReceived() {
        let unknown = InboxAction(id: "x", type: InboxDestinationType(rawValue: "future_type"), url: URL(string: "x://y"))
        let message = message()
        let event = make(message, action: unknown)
        #expect(property(event, "Action Type") == "future_type")
    }

    @Test
    func theEventCarriesNoElementProperty() throws {
        let event = try #require(make(message()))
        #expect(event.properties["Element"] == nil)
    }

    @Test
    func attributionFieldsAreCopiedFromTheStoredK() {
        let event = make(message())
        #expect(property(event, "$message") == "msg-1")
        #expect(property(event, "Message Type") == "campaign")
        #expect(property(event, "Message Name") == "BF Sale")
    }

    @Test
    func aMissingAttributionFieldIsLeftOffTheEvent() {
        let partial = message(attributionJSON: Data(#"{"tm":"tm-7","Message Type":"flow"}"#.utf8))
        let event = make(partial)
        #expect(property(event, "Message Type") == "flow")
        #expect(property(event, "$message") == nil)
        #expect(property(event, "Message Name") == nil)
    }

    @Test
    func aMessageWithNoAttributionStillProducesAClick() {
        let event = make(message(attributionJSON: nil))
        #expect(property(event, "Inbox Transmission ID") == "tm-7")
        #expect(property(event, "$message") == nil)
    }

    @Test
    func unreadableAttributionIsIgnored() {
        let event = make(message(attributionJSON: Data("{not json".utf8)))
        #expect(property(event, "Inbox Transmission ID") == "tm-7")
        #expect(property(event, "$message") == nil)
    }

    @Test
    func customPropertiesAreAddedToTheEvent() {
        let event = make(message(), properties: ["screen": "inbox", "position": 3])
        #expect(property(event, "screen") == "inbox")
        #expect(event?.properties["position"] as? Int == 3)
    }

    @Test
    func aCustomPropertyCannotReplaceABuiltInOne() {
        let message = message()
        let event = make(
            message,
            action: button("shop", in: message),
            properties: [
                "Action Type": "forged",
                "Inbox Transmission ID": "forged",
                "Button Label": "forged",
                "$message": "forged",
                "screen": "inbox"
            ]
        )
        #expect(property(event, "Action Type") == "deep_link")
        #expect(property(event, "Inbox Transmission ID") == "tm-7")
        #expect(property(event, "Button Label") == "Shop now")
        #expect(property(event, "$message") == "msg-1")
        #expect(property(event, "screen") == "inbox")
    }

    @Test
    func aReservedCustomKeyIsDroppedEvenWhenTheSDKHasNoValueForIt() {
        let event = make(message(attributionJSON: nil), properties: ["$message": "forged"])
        #expect(property(event, "$message") == nil)
    }

    @Test
    func eachClickGetsItsOwnUniqueID() throws {
        let first = try #require(make(message()))
        let second = try #require(make(message()))
        #expect(first.uniqueId != second.uniqueId)
    }

    @Test
    func aMessageIDOutsideTheLimitIsDropped() {
        #expect(make(message(id: String(repeating: "x", count: 65))) == nil)
        #expect(make(message(id: "")) == nil)
        #expect(make(message(id: String(repeating: "x", count: 64))) != nil)
    }

    @Test
    func aURLOverTheLimitIsDropped() {
        let long = message(defaultAction: action(.openUrl, "https://a.com/" + String(repeating: "x", count: 2048)))
        #expect(make(long) == nil)
    }

    @Test
    func aButtonLabelOverTheLimitIsDropped() {
        let long = InboxAction(id: "a", type: .openApp, url: nil)
        var message = message(actions: [long])
        message = InboxMessage(
            id: message.id,
            source: message.source,
            classification: message.classification,
            content: InboxContent(
                title: message.content.title,
                blocks: [.button(id: "a", label: String(repeating: "x", count: 256), action: long)],
                actions: message.content.actions
            ),
            presentation: message.presentation,
            state: message.state,
            consent: message.consent,
            receivedAt: message.receivedAt
        )
        #expect(make(message, action: long) == nil)
    }

    @Test
    func trackingAClickDispatchesItWithoutTouchingTheStore() async throws {
        let appGroup = InboxStoreFixtures.temporaryAppGroup()
        let store = InboxStoreFixtures.store(appGroup: appGroup)
        await InboxStoreFixtures.capture(store, "tm-7", sentAfterBase: 1)
        let captured = ClickRecorder()
        let inbox = MobileInbox(
            store: store,
            companyID: { InboxStoreFixtures.company },
            dispatchClick: { captured.add($0) }
        )
        let before = try await inbox.fetchPage()
        let stored = try #require(before.messages.first)

        inbox.trackMessageClick(stored)

        #expect(captured.events.count == 1)
        let afterPage = try await inbox.fetchPage()
        let after = try #require(afterPage.messages.first)
        #expect(after.isRead == stored.isRead)
        #expect(after.isArchived == stored.isArchived)
    }

    @Test
    func aStateChangeDoesNotDispatchAClick() async throws {
        let appGroup = InboxStoreFixtures.temporaryAppGroup()
        let store = InboxStoreFixtures.store(appGroup: appGroup)
        await InboxStoreFixtures.capture(store, "tm-7", sentAfterBase: 1)
        let captured = ClickRecorder()
        let inbox = MobileInbox(
            store: store,
            companyID: { InboxStoreFixtures.company },
            dispatchClick: { captured.add($0) }
        )

        try await inbox.setMessageState(.read, for: "tm-7")

        #expect(captured.events.isEmpty)
    }
}

private final class ClickRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [Event] = []

    var events: [Event] { lock.withLock { recorded } }

    func add(_ event: Event) {
        lock.withLock { recorded.append(event) }
    }
}
#endif
