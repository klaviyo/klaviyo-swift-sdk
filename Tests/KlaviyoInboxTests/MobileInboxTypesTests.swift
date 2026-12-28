//
//  MobileInboxTypesTests.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 12/10/26.
//

@testable import KlaviyoInbox
import Foundation
import KlaviyoInboxCore
import KlaviyoInboxTestSupport
#if canImport(Testing)
import Testing

/// The `types` scope on the public inbox calls, read the way a host uses them.
@Suite
struct MobileInboxTypesTests {
    private let appGroup = InboxStoreFixtures.temporaryAppGroup()
    private let company = InboxStoreFixtures.company

    private func makeInbox() -> (inbox: MobileInbox, store: InboxStore) {
        let store = InboxStoreFixtures.store(appGroup: appGroup)
        return (MobileInbox(store: store, companyID: { company }), store)
    }

    /// Two pushes and two messages of a type this SDK has no case for, newest first:
    /// u-email, p-new, u-coupon, p-old.
    private func populate(_ store: InboxStore) async {
        let base = InboxStoreFixtures.baseDate
        let records = [
            InboxStoreFixtures.record(tm: "p-old", sentAt: base.addingTimeInterval(1)),
            InboxStoreFixtures.unknownRecord(tm: "u-coupon", type: "coupon", sentAt: base.addingTimeInterval(2)),
            InboxStoreFixtures.record(tm: "p-new", sentAt: base.addingTimeInterval(3)),
            InboxStoreFixtures.unknownRecord(tm: "u-email", type: "email", sentAt: base.addingTimeInterval(4))
        ]
        for record in records {
            _ = await store.capture(record, companyID: company)
        }
    }

    private func ids(_ inbox: MobileInbox, types: Set<InboxMessageType>?) async throws -> [String] {
        let page = try await inbox.fetchPage(InboxQuery(types: types))
        return page.messages.map(\.id)
    }

    private func fetchError(_ inbox: MobileInbox, _ query: InboxQuery) async -> InboxError? {
        do {
            _ = try await inbox.fetchPage(query)
            return nil
        } catch let error as InboxError {
            return error
        } catch {
            return nil
        }
    }

    // MARK: Pages

    @Test
    func theDefaultReturnsEveryTypeIncludingAnUnknownOne() async throws {
        let (inbox, store) = makeInbox()
        await populate(store)
        let found = try await ids(inbox, types: nil)
        #expect(found == ["u-email", "p-new", "u-coupon", "p-old"])
    }

    @Test
    func pushExcludesUnknownRowsAndUnknownReturnsOnlyThem() async throws {
        let (inbox, store) = makeInbox()
        await populate(store)
        let pushes = try await ids(inbox, types: [.push])
        let unknowns = try await ids(inbox, types: [.unknown])
        #expect(pushes == ["p-new", "p-old"])
        #expect(unknowns == ["u-email", "u-coupon"])
    }

    @Test
    func namingBothTypesReturnsBothAndAnEmptySetReturnsNothing() async throws {
        let (inbox, store) = makeInbox()
        await populate(store)
        let both = try await ids(inbox, types: [.push, .unknown])
        let none = try await ids(inbox, types: [])
        #expect(both == ["u-email", "p-new", "u-coupon", "p-old"])
        #expect(none.isEmpty)
    }

    @Test
    func aMappedMessageReportsTheTypeItWasFilteredBy() async throws {
        let (inbox, store) = makeInbox()
        await populate(store)
        let pushes = try await inbox.fetchPage(InboxQuery(types: [.push]))
        let unknowns = try await inbox.fetchPage(InboxQuery(types: [.unknown]))
        #expect(pushes.messages.allSatisfy { $0.type == .push })
        #expect(unknowns.messages.allSatisfy { $0.type == .unknown })
    }

    @Test
    func aPushWithADamagedContentBlobIsReturnedAsAPushNeverAsUnknown() async throws {
        let (inbox, store) = makeInbox()
        await populate(store)
        try InboxStoreFixtures.execute("UPDATE ZINBOXMESSAGE SET ZCONTENT = X'00' WHERE ZTRANSMISSIONID = 'p-new';", in: appGroup)

        let pushes = try await inbox.fetchPage(InboxQuery(types: [.push]))
        let unknowns = try await ids(inbox, types: [.unknown])
        let damaged = pushes.messages.first { $0.id == "p-new" }
        #expect(damaged?.type == .push)
        #expect(!unknowns.contains("p-new"))
        guard case .push? = damaged?.content else {
            Issue.record("a host that filters to push must always get push content")
            return
        }
    }

    // MARK: Cursors

    @Test
    func aCursorIssuedUnderPushIsRejectedUnderNilAndUnknownAndAcceptedUnderPushAgain() async throws {
        let (inbox, store) = makeInbox()
        await populate(store)
        let first = try await inbox.fetchPage(InboxQuery(pageSize: 1, types: [.push]))
        let cursor = try #require(first.nextCursor)

        let underNil = await fetchError(inbox, InboxQuery(pageSize: 1, cursor: cursor, types: nil))
        let underUnknown = await fetchError(inbox, InboxQuery(pageSize: 1, cursor: cursor, types: [.unknown]))
        let underEmpty = await fetchError(inbox, InboxQuery(pageSize: 1, cursor: cursor, types: []))
        #expect(underNil == .invalidCursor)
        #expect(underUnknown == .invalidCursor)
        #expect(underEmpty == .invalidCursor)

        let second = try await inbox.fetchPage(InboxQuery(pageSize: 1, cursor: cursor, types: [.push]))
        #expect(second.messages.map(\.id) == ["p-old"])
    }

    @Test
    func aCursorFromADefaultQueryIsRejectedUnderASingleType() async throws {
        let (inbox, store) = makeInbox()
        await populate(store)
        let first = try await inbox.fetchPage(InboxQuery(pageSize: 1))
        let cursor = try #require(first.nextCursor)
        let underPush = await fetchError(inbox, InboxQuery(pageSize: 1, cursor: cursor, types: [.push]))
        #expect(underPush == .invalidCursor)
    }

    @Test
    func nilAndASetListingEveryTypeShareCursors() async throws {
        let (inbox, store) = makeInbox()
        await populate(store)
        let fromNil = try await inbox.fetchPage(InboxQuery(pageSize: 1, types: nil))
        let fromBoth = try await inbox.fetchPage(InboxQuery(pageSize: 1, types: [.push, .unknown]))
        let nilCursor = try #require(fromNil.nextCursor)
        let bothCursor = try #require(fromBoth.nextCursor)

        let nilContinuedAsBoth = try await inbox.fetchPage(InboxQuery(pageSize: 1, cursor: nilCursor, types: [.push, .unknown]))
        let bothContinuedAsNil = try await inbox.fetchPage(InboxQuery(pageSize: 1, cursor: bothCursor, types: nil))
        #expect(nilContinuedAsBoth.messages.map(\.id) == ["p-new"])
        #expect(bothContinuedAsNil.messages.map(\.id) == ["p-new"])
    }

    @Test
    func pagingThroughASingleTypeWalksOnlyThatType() async throws {
        let (inbox, store) = makeInbox()
        await populate(store)
        var walked: [String] = []
        var cursor: InboxCursor?
        repeat {
            let page = try await inbox.fetchPage(InboxQuery(pageSize: 1, cursor: cursor, types: [.unknown]))
            walked += page.messages.map(\.id)
            cursor = page.nextCursor
        } while cursor != nil
        #expect(walked == ["u-email", "u-coupon"])
    }

    // MARK: Count, clear and bulk state

    @Test
    func theUnreadCountFollowsTheTypes() async throws {
        let (inbox, store) = makeInbox()
        await populate(store)
        let all = try await inbox.fetchUnreadCount()
        let pushes = try await inbox.fetchUnreadCount(types: [.push])
        let unknowns = try await inbox.fetchUnreadCount(types: [.unknown])
        let both = try await inbox.fetchUnreadCount(types: [.push, .unknown])
        let none = try await inbox.fetchUnreadCount(types: [])
        #expect(all == 4)
        #expect(pushes == 2)
        #expect(unknowns == 2)
        #expect(both == 4)
        #expect(none == 0)
    }

    @Test
    func clearAllRemovesOnlyTheNamedTypes() async throws {
        let (inbox, store) = makeInbox()
        await populate(store)
        let removedNothing = try await inbox.clearAll(types: [])
        let removedUnknowns = try await inbox.clearAll(types: [.unknown])
        let remaining = try await ids(inbox, types: nil)
        #expect(removedNothing == 0)
        #expect(removedUnknowns == 2)
        #expect(remaining == ["p-new", "p-old"])
    }

    @Test
    func clearAllWithTheDefaultRemovesEveryType() async throws {
        let (inbox, store) = makeInbox()
        await populate(store)
        let removed = try await inbox.clearAll()
        #expect(removed == 4)
    }

    @Test
    func aBulkStateChangeFollowsTheFilterTypes() async throws {
        let (inbox, store) = makeInbox()
        await populate(store)
        let changed = try await inbox.setMessageState(.read, matching: .where(read: .all, archive: .all, types: [.unknown]))
        let unreadPushes = try await inbox.fetchUnreadCount(types: [.push])
        let unreadUnknowns = try await inbox.fetchUnreadCount(types: [.unknown])
        #expect(changed == 2)
        #expect(unreadPushes == 2)
        #expect(unreadUnknowns == 0)
    }

    @Test
    func aBulkStateChangeWithTheDefaultFilterTouchesEveryType() async throws {
        let (inbox, store) = makeInbox()
        await populate(store)
        let changed = try await inbox.setMessageState(.read, matching: .allMessages)
        #expect(changed == 4)
    }

    @Test
    func theSingleAndByIDCallsAreUnaffectedByTypes() async throws {
        let (inbox, store) = makeInbox()
        await populate(store)
        let single = try await inbox.setMessageState(.read, for: "u-coupon")
        let byIDs = try await inbox.setMessageState(.read, for: ["p-new", "u-email"])
        #expect(single)
        #expect(byIDs == 2)
    }
}

#endif
