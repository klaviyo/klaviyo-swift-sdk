//
//  InboxStoreTypeScopeTests.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 12/10/26.
//

@testable import KlaviyoInboxCore
import Foundation
import KlaviyoInboxTestSupport
#if canImport(Testing)
import Testing

/// `InboxTypeScope` on the store's page, unread count, clear and bulk state change. The rule is
/// `type IN named OR (includeUnknown AND type NOT IN knownTypes)` over the raw stored type string.
@Suite
struct InboxStoreTypeScopeTests {
    private let appGroup = InboxStoreFixtures.temporaryAppGroup()
    private let company = InboxStoreFixtures.company

    private let push = InboxTypeScope(named: ["push"], includeUnknown: false)
    private let unknown = InboxTypeScope(named: [], includeUnknown: true)
    private let everything = InboxTypeScope(named: ["push"], includeUnknown: true)
    private let nothing = InboxTypeScope(named: [], includeUnknown: false)

    private func makeStore() -> InboxStore {
        InboxStoreFixtures.store(appGroup: appGroup)
    }

    /// Two pushes and two messages of types this SDK has no case for, newest first: u-email, p-new, u-coupon, p-old.
    private func populate(_ store: InboxStore) async {
        let base = InboxStoreFixtures.baseDate
        _ = await store.capture(InboxStoreFixtures.record(tm: "p-old", sentAt: base.addingTimeInterval(1)), companyID: company)
        _ = await store.capture(
            InboxStoreFixtures.unknownRecord(tm: "u-coupon", type: "coupon", sentAt: base.addingTimeInterval(2)),
            companyID: company
        )
        _ = await store.capture(InboxStoreFixtures.record(tm: "p-new", sentAt: base.addingTimeInterval(3)), companyID: company)
        _ = await store.capture(
            InboxStoreFixtures.unknownRecord(tm: "u-email", type: "email", sentAt: base.addingTimeInterval(4)),
            companyID: company
        )
    }

    private func ids(_ store: InboxStore, _ scope: InboxTypeScope?) async throws -> [String] {
        let page = try await store.page(companyID: company, limit: 10, after: nil, types: scope)
        return page.messages.map(\.id)
    }

    // MARK: Paging

    @Test
    func noScopeReturnsEveryTypeIncludingUnknownOnes() async throws {
        let store = makeStore()
        await populate(store)
        let found = try await ids(store, nil)
        #expect(found == ["u-email", "p-new", "u-coupon", "p-old"])
    }

    @Test
    func aPushScopeLeavesOutEveryUnknownType() async throws {
        let store = makeStore()
        await populate(store)
        let found = try await ids(store, push)
        #expect(found == ["p-new", "p-old"])
    }

    @Test
    func anUnknownScopeReturnsOnlyTypesTheSDKHasNoCaseFor() async throws {
        let store = makeStore()
        await populate(store)
        let found = try await ids(store, unknown)
        #expect(found == ["u-email", "u-coupon"])
    }

    @Test
    func aScopeNamingBothMatchesTheSameAsNoScope() async throws {
        let store = makeStore()
        await populate(store)
        let all = try await ids(store, everything)
        let none = try await ids(store, nil)
        #expect(all == none)
    }

    @Test
    func anEmptyScopeReturnsNothing() async throws {
        let store = makeStore()
        await populate(store)
        let found = try await ids(store, nothing)
        #expect(found.isEmpty)
    }

    @Test
    func pagingFollowsTheScopeAcrossPages() async throws {
        let store = makeStore()
        await populate(store)
        let first = try await store.page(companyID: company, limit: 1, after: nil, types: push)
        #expect(first.messages.map(\.id) == ["p-new"])
        #expect(first.next != nil)
        let second = try await store.page(companyID: company, limit: 1, after: first.next, types: push)
        #expect(second.messages.map(\.id) == ["p-old"])
        #expect(second.next == nil)
    }

    // MARK: The raw type string

    @Test
    func aTypeIsMatchedByItsRawStringSoADifferentSpellingIsUnknown() async throws {
        let store = makeStore()
        let record = InboxStoreFixtures.unknownRecord(tm: "u-case", type: "Push")
        _ = await store.capture(record, companyID: company)
        let asPush = try await ids(store, push)
        let asUnknown = try await ids(store, unknown)
        #expect(asPush.isEmpty)
        #expect(asUnknown == ["u-case"])
    }

    @Test
    func aPushWithADamagedContentBlobIsStillAPush() async throws {
        let store = makeStore()
        await populate(store)
        try InboxStoreFixtures.execute("UPDATE ZINBOXMESSAGE SET ZCONTENT = X'00' WHERE ZTRANSMISSIONID = 'p-new';", in: appGroup)

        let asPush = try await ids(store, push)
        let asUnknown = try await ids(store, unknown)
        #expect(asPush == ["p-new", "p-old"])
        #expect(!asUnknown.contains("p-new"))
        let page = try await store.page(companyID: company, limit: 10, after: nil, types: push)
        guard case .push? = page.messages.first?.record.content else {
            Issue.record("a damaged push must still read as push content")
            return
        }
    }

    // MARK: Count, clear and bulk state

    @Test
    func theUnreadCountFollowsTheScope() async throws {
        let store = makeStore()
        await populate(store)
        let all = try await store.unreadCount(companyID: company)
        let pushes = try await store.unreadCount(companyID: company, types: push)
        let unknowns = try await store.unreadCount(companyID: company, types: unknown)
        let both = try await store.unreadCount(companyID: company, types: everything)
        let none = try await store.unreadCount(companyID: company, types: nothing)
        #expect(all == 4)
        #expect(pushes == 2)
        #expect(unknowns == 2)
        #expect(both == 4)
        #expect(none == 0)
    }

    @Test
    func clearRemovesOnlyTheScopedTypes() async throws {
        let store = makeStore()
        await populate(store)
        let removed = try await store.clear(companyID: company, types: unknown)
        let remaining = try await ids(store, nil)
        #expect(removed == 2)
        #expect(remaining == ["p-new", "p-old"])
    }

    @Test
    func clearWithAnEmptyScopeRemovesNothingAndPostsNoSignal() async throws {
        let signal = RecordingInboxChangeSignal()
        let store = InboxStoreFixtures.store(appGroup: appGroup, changeSignal: signal)
        await populate(store)
        let postsBefore = signal.postCount
        let removed = try await store.clear(companyID: company, types: nothing)
        let remaining = try await ids(store, nil)
        #expect(removed == 0)
        #expect(remaining.count == 4)
        #expect(signal.postCount == postsBefore)
    }

    @Test
    func clearWithNoScopeRemovesEveryType() async throws {
        let store = makeStore()
        await populate(store)
        let removed = try await store.clear(companyID: company)
        #expect(removed == 4)
    }

    @Test
    func aBulkStateChangeAffectsOnlyTheScopedTypes() async throws {
        let store = makeStore()
        await populate(store)
        let changed = try await store.setState(true, for: .read, companyID: company, types: unknown)
        let unreadPushes = try await store.unreadCount(companyID: company, types: push)
        let unreadUnknowns = try await store.unreadCount(companyID: company, types: unknown)
        #expect(changed == 2)
        #expect(unreadPushes == 2)
        #expect(unreadUnknowns == 0)
    }

    @Test
    func aBulkStateChangeWithAnEmptyScopeChangesNothing() async throws {
        let store = makeStore()
        await populate(store)
        let changed = try await store.setState(true, for: .read, companyID: company, types: nothing)
        #expect(changed == 0)
    }

    // MARK: The scope itself

    @Test
    func aScopeThatListsEveryTypeIsTheSameValueAsNoScopeForACursor() {
        #expect(everything.token == "all")
        #expect(everything.matchesEverything)
        #expect(everything.predicate == nil)
    }

    @Test
    func theTokensOfTheOtherScopesAreDistinct() {
        let tokens = [push.token, unknown.token, nothing.token, everything.token]
        #expect(Set(tokens).count == 4)
        #expect(push.token == "push")
        #expect(unknown.token == "unknown")
        #expect(nothing.token == "none")
    }
}

#endif
