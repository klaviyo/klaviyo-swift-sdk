//
//  InboxServerSyncTests.swift
//  klaviyo-swift-sdk
//

@_spi(KlaviyoPrivate) @testable import KlaviyoInbox
import Foundation
import KlaviyoInboxCore
import KlaviyoInboxTestSupport
#if canImport(Testing)
import Testing

/// The mock server and the sync path: JSON:API parsing, lenient decoding, paging, and the upsert that
/// collapses a captured push and the server's copy of the same send onto one row.
@Suite
struct InboxServerSyncTests {
    private let appGroup = InboxStoreFixtures.temporaryAppGroup()
    private let company = InboxStoreFixtures.company

    private func makeInbox(company: String?) -> (inbox: MobileInbox, store: InboxStore) {
        let store = InboxStoreFixtures.store(appGroup: appGroup)
        return (MobileInbox(store: store, companyID: { company }), store)
    }

    private func mock() -> MockInboxServerClient {
        MockInboxServerClient(pages: [Data(InboxServerFixtures.page.utf8)])
    }

    // MARK: - Parsing

    @Test
    func theFixturePageDecodesEveryShapeAndSkipsOnlyTheMessageWithoutATitle() throws {
        let page = try InboxServerPageParser.parse(Data(InboxServerFixtures.page.utf8))
        #expect(page.messages.map(\.id) == [
            "push-derived-1", "email-derived-1", "sms-derived-1", "native-blocks-1", "unknown-channel-1"
        ])
        #expect(page.nextCursor == nil)
    }

    @Test
    func thePushDerivedMessageCarriesItsDedupeKeyAndSender() throws {
        let page = try InboxServerPageParser.parse(Data(InboxServerFixtures.page.utf8))
        let push = try #require(page.messages.first { $0.id == "push-derived-1" })
        #expect(push.source.channel == "push")
        #expect(push.source.dedupeKey == "tm-push-1")
        #expect(push.classification.priority == 5)
        #expect(push.classification.extras == ["segment": "vip"])
    }

    @Test
    func theEmailAndSMSMessagesAreLinkOutAndHtmlHostedWithTheirDetailURL() throws {
        let page = try InboxServerPageParser.parse(Data(InboxServerFixtures.page.utf8))
        let email = try #require(page.messages.first { $0.id == "email-derived-1" })
        let sms = try #require(page.messages.first { $0.id == "sms-derived-1" })
        #expect(email.content.format == "link_out")
        #expect(email.content.detailURL == URL(string: "https://example.com/orders/1"))
        #expect(sms.content.format == "html_hosted")
        #expect(sms.content.detailURL == URL(string: "https://example.com/verify"))
    }

    @Test
    func theNativeMessageKeepsItsBlocksAndPinnedState() throws {
        let page = try InboxServerPageParser.parse(Data(InboxServerFixtures.page.utf8))
        let native = try #require(page.messages.first { $0.id == "native-blocks-1" })
        #expect(native.content.blocks.count == 3)
        guard case let .button(_, label, action) = native.content.blocks[2] else {
            Issue.record("the third block should be a button")
            return
        }
        #expect(label == "See details")
        #expect(action.type == "deep_link")
        #expect(native.state.pinned)
    }

    @Test
    func theUnknownChannelAndBlockTypeDecodeWithoutDroppingTheMessage() throws {
        let page = try InboxServerPageParser.parse(Data(InboxServerFixtures.page.utf8))
        let unknown = try #require(page.messages.first { $0.id == "unknown-channel-1" })
        #expect(unknown.source.channel == "carrier_pigeon")
        guard case let .unknown(type, _) = unknown.content.blocks.last else {
            Issue.record("the carousel block should be unknown")
            return
        }
        #expect(type == "carousel")
    }

    @Test
    func aResourceWithoutAnIDIsSkippedAndTheRestSurvive() throws {
        let json = """
        {"data": [
          {"type": "inbox-message", "attributes": {"content": {"title": "No id"}}},
          {"type": "inbox-message", "id": "ok", "attributes": {"content": {"title": "Fine"}}}
        ], "links": {"next": null}}
        """
        let page = try InboxServerPageParser.parse(Data(json.utf8))
        #expect(page.messages.map(\.id) == ["ok"])
    }

    @Test
    func aPageThatIsNotAJSONAPIObjectFails() {
        #expect(throws: (any Error).self) { try InboxServerPageParser.parse(Data(#"{"nope": 1}"#.utf8)) }
    }

    @Test
    func theNextCursorIsReadFromEitherBracketFormAndPercentDecoded() throws {
        for link in [
            "https://api.example.com/inbox?page[cursor]=abc%3D",
            "https://api.example.com/inbox?page%5Bcursor%5D=abc%3D"
        ] {
            let encoded = #"{"data": [], "links": {"next": "\#(link)"}}"#
            let page = try InboxServerPageParser.parse(Data(encoded.utf8))
            #expect(page.nextCursor == "abc=", Comment(rawValue: link))
        }
    }

    // MARK: - Sync

    @Test
    func aSyncBeforeInitializeStoresNothing() async throws {
        let (inbox, store) = makeInbox(company: nil)
        let result = try await inbox.refreshFromServer(mock())
        #expect(result == InboxSyncResult(inserted: 0, updated: 0, skipped: 0))
        let page = try await store.page(companyID: company, limit: 10, after: nil)
        #expect(page.messages.isEmpty)
    }

    @Test
    func aSyncInsertsEveryDecodableMessageForTheCurrentCompany() async throws {
        let (inbox, store) = makeInbox(company: company)
        let result = try await inbox.refreshFromServer(mock())
        #expect(result.inserted == 5)
        let page = try await store.page(companyID: company, limit: 10, after: nil)
        #expect(page.messages.count == 5)
        #expect(page.messages.allSatisfy { $0.companyID == company })
    }

    @Test
    func syncingTwiceUpdatesInPlaceRatherThanDuplicating() async throws {
        let (inbox, store) = makeInbox(company: company)
        _ = try await inbox.refreshFromServer(mock())
        let second = try await inbox.refreshFromServer(mock())
        #expect(second.inserted == 0)
        #expect(second.updated == 5)
        let page = try await store.page(companyID: company, limit: 10, after: nil)
        #expect(page.messages.count == 5)
    }

    @Test
    func anEveryMessagePageWalksEachPageOnce() async throws {
        let (inbox, store) = makeInbox(company: company)
        let client = MockInboxServerClient(pages: InboxServerFixtures.pagedJSON().map { Data($0.utf8) })
        let result = try await inbox.refreshFromServer(client)
        #expect(result.inserted == 2)
        let page = try await store.page(companyID: company, limit: 10, after: nil)
        #expect(Set(page.messages.map(\.id)) == ["page-1", "page-2"])
    }

    // MARK: - Dedupe against a captured push

    /// The server's id is opaque and need not match the push's transmission id. A captured push and the
    /// server's copy of the same send must still collapse to one row, matched on `dedupe_key`, with the
    /// server's id and state winning.
    @Test
    func aCapturedPushAndAServerCopyWithADifferentIDCollapseToOneRow() async throws {
        let (inbox, store) = makeInbox(company: company)
        // The fixture's server copy has id `push-derived-1` and dedupe_key `tm-push-1`; the captured push's
        // id is its transmission id `tm-push-1`, so the two ids differ.
        await store.capture(InboxStoreFixtures.push(tm: "tm-push-1"))
        _ = try await store.setRead(true, id: "tm-push-1", companyID: company)

        let result = try await inbox.refreshFromServer(mock())

        #expect(result.inserted == 4, "the server copy updates the captured row; the other four are new")
        let page = try await store.page(companyID: company, limit: 10, after: nil)
        let matching = page.messages.filter { $0.envelope.source.dedupeKey == "tm-push-1" }
        #expect(matching.count == 1, "one row for the send, not two")
        let row = try #require(matching.first)
        #expect(row.id == "push-derived-1", "the server's opaque id wins")
        #expect(row.envelope.id == "push-derived-1")
        #expect(row.state.readAt == nil, "the server reports unread, and its state wins")
        #expecttry await (store.message(id: "tm-push-1") == nil, "the captured id no longer addresses the row")
        #expecttry await (store.message(id: "push-derived-1") != nil)
    }

    /// With no dedupe key or source send id on either side, a second page of the same message updates its
    /// row rather than inserting a duplicate.
    @Test
    func aMessageWithNoDedupeKeyIsMatchedOnItsOwnServerID() async throws {
        let (inbox, store) = makeInbox(company: company)
        let json = """
        {"data": [{"type": "inbox-message", "id": "server-1", "attributes": {"content": {"title": "Hi"}}}],
         "links": {"next": null}}
        """
        _ = try await inbox.refreshFromServer(MockInboxServerClient(json: json))
        let second = try await inbox.refreshFromServer(MockInboxServerClient(json: json))
        #expect(second.inserted == 0)
        #expect(second.updated == 1)
        let page = try await store.page(companyID: company, limit: 10, after: nil)
        #expect(page.messages.count == 1)
    }

    /// A server message whose dedupe key comes only from `source_send_id` still matches the captured push.
    @Test
    func dedupeFallsBackToTheSourceSendID() async throws {
        let (inbox, store) = makeInbox(company: company)
        await store.capture(InboxStoreFixtures.push(tm: "tm-push-1"))
        let json = """
        {"data": [{"type": "inbox-message", "id": "server-9",
                   "attributes": {"source": {"channel": "push", "mode": "derived",
                                             "source_send_id": "tm-push-1"},
                                  "content": {"title": "Hi"}}}],
         "links": {"next": null}}
        """
        _ = try await inbox.refreshFromServer(MockInboxServerClient(json: json))
        let page = try await store.page(companyID: company, limit: 10, after: nil)
        #expect(page.messages.count == 1)
        #expect(page.messages.first?.id == "server-9")
    }

    // MARK: - Read/archive round trip through the public model

    @Test
    func readAndArchiveRoundTripThroughThePublicPages() async throws {
        let (inbox, store) = makeInbox(company: company)
        await store.capture(InboxStoreFixtures.push(tm: "tm-1"))
        let first = try await inbox.fetchPage()
        let message = try #require(first.messages.first)
        #expect(!message.isRead)
        #expect(!message.isArchived)

        try await inbox.setMessageState(.read, for: message.id)
        try await inbox.setMessageState(.archived, for: message.id)

        let archivedPage = try await inbox.fetchPage(InboxQuery(archiveFilter: .archived))
        let readAndArchived = try #require(archivedPage.messages.first)
        #expect(readAndArchived.isRead)
        #expect(readAndArchived.isArchived)
        #expect(readAndArchived.state.readAt != nil)
        #expect(readAndArchived.state.dismissedAt != nil)

        try await inbox.setMessageState(.unread, for: message.id)
        try await inbox.setMessageState(.unarchived, for: message.id)
        let clearedPage = try await inbox.fetchPage()
        let cleared = try #require(clearedPage.messages.first)
        #expect(!cleared.isRead)
        #expect(!cleared.isArchived)
        #expect(cleared.state.readAt == nil)
        #expect(cleared.state.dismissedAt == nil)
    }
}

#endif
