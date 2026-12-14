//
//  InboxStoreExpiryTests.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 12/11/26.
//

@testable import KlaviyoInboxCore
import CoreData
import Foundation
import KlaviyoInboxTestSupport
#if canImport(Testing)
import Testing

/// The purge and the not-expired exclusion. The rule: a message is expired when `expiresAt <= now`, a nil
/// expiry never expires, the purge runs when the store opens and before each read, and queries, counts,
/// clears and state changes leave an expired message out.
@Suite
struct InboxStoreExpiryTests {
    private let appGroup = InboxStoreFixtures.temporaryAppGroup()
    private let company = InboxStoreFixtures.company
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    /// A clock a test moves forward by hand.
    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var current: Date

        init(_ date: Date) { current = date }

        var date: Date {
            lock.lock()
            defer { lock.unlock() }
            return current
        }

        func set(_ date: Date) {
            lock.lock()
            current = date
            lock.unlock()
        }
    }

    private func makeStore(
        _ clock: Clock,
        signal: InboxChangeSignaling = RecordingInboxChangeSignal(),
        maxMessages: Int = InboxStore.defaultMaxMessages
    ) -> InboxStore {
        InboxStoreFixtures.store(
            appGroup: appGroup,
            maxMessages: maxMessages,
            changeSignal: signal,
            now: { clock.date }
        )
    }

    /// A push captured at `sentAfterBase`, expiring `seconds` after `start`, or never when nil.
    private func capture(
        _ store: InboxStore,
        _ id: String,
        expiresAfter seconds: TimeInterval?,
        sentAfterBase sent: TimeInterval = 1,
        unknownType: String? = nil
    ) async {
        var record = unknownType.map { InboxStoreFixtures.unknownRecord(tm: id, type: $0) }
            ?? InboxStoreFixtures.record(tm: id)
        record.sentAt = InboxStoreFixtures.baseDate.addingTimeInterval(sent)
        record.expiresAt = seconds.map { start.addingTimeInterval($0) }
        _ = await store.capture(record, companyID: company)
    }

    /// How many rows the table holds, read from a second connection so it sees what is stored, not what a
    /// query hides.
    private func rowCount() -> Int {
        do {
            let count = try InboxStoreFixtures.query("SELECT COUNT(*) FROM ZINBOXMESSAGE;", in: appGroup)
            return Int(count ?? "") ?? -1
        } catch {
            Issue.record("count failed: \(error)")
            return -1
        }
    }

    private func ids(_ store: InboxStore) async throws -> [String] {
        try await store.page(companyID: company, limit: 50, after: nil).messages.map(\.id)
    }

    // MARK: Boundary and nil

    @Test
    func aMessageExpiresExactlyAtItsExpiryAndNotBefore() async throws {
        let clock = Clock(start)
        let store = makeStore(clock)
        await capture(store, "at-boundary", expiresAfter: 10)
        await capture(store, "just-after", expiresAfter: 11)

        clock.set(start.addingTimeInterval(9.999))
        let before = try await ids(store)
        #expect(Set(before) == ["at-boundary", "just-after"])

        clock.set(start.addingTimeInterval(10))
        let atBoundary = try await ids(store)
        #expect(atBoundary == ["just-after"], "expiresAt <= now is expired")
    }

    @Test
    func aMessageWithNoExpiryIsNeverTouched() async throws {
        let clock = Clock(start)
        let store = makeStore(clock)
        await capture(store, "forever", expiresAfter: nil)
        clock.set(start.addingTimeInterval(10_000_000_000))
        let found = try await ids(store)
        #expect(found == ["forever"])
        #expect(rowCount() == 1)
    }

    // MARK: Purge timing

    @Test
    func aMessageThatExpiresBetweenPurgesIsGoneFromTheNextRead() async throws {
        let clock = Clock(start)
        let store = makeStore(clock)
        await capture(store, "soon", expiresAfter: 60)
        let before = try await ids(store)
        #expect(before == ["soon"])

        clock.set(start.addingTimeInterval(61))
        let after = try await ids(store)
        #expect(after.isEmpty, "never shown once expired, with no restart in between")
        #expect(rowCount() == 0, "and the read purged it")
    }

    @Test
    func theStoreOpensAndPurgesWithoutAnyRead() async throws {
        let clock = Clock(start)
        let first = makeStore(clock)
        await capture(first, "soon", expiresAfter: 60)
        await capture(first, "later", expiresAfter: 6000)
        #expect(rowCount() == 2)

        // A new store is a new process, such as the extension. Clearing another company opens it and reads
        // nothing of this company's.
        clock.set(start.addingTimeInterval(120))
        let reopened = makeStore(clock)
        let removed = try await reopened.clear(companyID: "someone-else")
        #expect(removed == 0)
        #expect(rowCount() == 1, "the open purge removed the expired row")
    }

    @Test
    func anExpiredMessageOfAnUnknownTypeIsPurgedToo() async throws {
        let clock = Clock(start)
        let store = makeStore(clock)
        await capture(store, "coupon", expiresAfter: 10, unknownType: "coupon")
        await capture(store, "push", expiresAfter: 10)
        clock.set(start.addingTimeInterval(10))
        let found = try await ids(store)
        #expect(found.isEmpty)
        #expect(rowCount() == 0)
    }

    @Test
    func aPushThatArrivesAlreadyExpiredIsNeverReturnedAndIsRemoved() async throws {
        let clock = Clock(start)
        let store = makeStore(clock)
        var record = InboxStoreFixtures.record(tm: "late")
        record.expiresAt = start.addingTimeInterval(-60)
        let result = await store.capture(record, companyID: company)
        #expect(result == .captured)
        let found = try await ids(store)
        #expect(found.isEmpty)
        #expect(rowCount() == 0)
    }

    // MARK: Exclusion before any purge

    /// The predicate alone, on a row the purge has not removed.
    @Test
    func theNotExpiredPredicateHidesAnUnpurgedRow() async throws {
        let clock = Clock(start)
        let store = makeStore(clock)
        await capture(store, "soon", expiresAfter: 10)
        await capture(store, "forever", expiresAfter: nil)
        let probe = start.addingTimeInterval(10)

        let visible = try await store.perform { context -> Int in
            let request = NSFetchRequest<NSManagedObject>(entityName: InboxStoreModel.entityName)
            request.predicate = InboxStore.notExpired(at: probe)
            return try context.count(for: request)
        }
        #expect(visible == 1)
        #expect(rowCount() == 2, "nothing was purged")
    }

    @Test
    func clearLeavesOutAnExpiredRowThatHasNotBeenPurged() async throws {
        let clock = Clock(start)
        let store = makeStore(clock)
        await capture(store, "soon", expiresAfter: 10)
        await capture(store, "forever", expiresAfter: nil)
        // Past the expiry without a read, so no purge has run since.
        clock.set(start.addingTimeInterval(20))
        let removed = try await store.clear(companyID: company)
        #expect(removed == 1, "the expired row is neither removed nor counted")
        #expect(rowCount() == 1)
    }

    @Test
    func aFilterBasedStateChangeLeavesOutAnExpiredRow() async throws {
        let clock = Clock(start)
        let store = makeStore(clock)
        await capture(store, "soon", expiresAfter: 10)
        await capture(store, "forever", expiresAfter: nil)
        clock.set(start.addingTimeInterval(20))
        let changed = try await store.setState(true, for: .read, companyID: company)
        #expect(changed == 1)
    }

    @Test
    func stateChangesByIDTreatAnExpiredRowAsMissing() async throws {
        let clock = Clock(start)
        let store = makeStore(clock)
        await capture(store, "soon", expiresAfter: 10)
        await capture(store, "forever", expiresAfter: nil)
        clock.set(start.addingTimeInterval(20))

        let single = try await store.setRead(true, id: "soon", companyID: company)
        let byIDs = try await store.setState(true, for: .read, companyID: company, ids: ["soon", "forever"])
        #expect(single == .missing)
        #expect(byIDs == 1)
    }

    @Test
    func lookupsByIDDoNotReturnAnExpiredRow() async throws {
        let clock = Clock(start)
        let store = makeStore(clock)
        await capture(store, "soon", expiresAfter: 10)
        clock.set(start.addingTimeInterval(20))
        let scoped = try await store.message(id: "soon", companyID: company)
        let unscoped = try await store.message(id: "soon")
        #expect(scoped == nil)
        #expect(unscoped == nil)
    }

    @Test
    func theUnreadCountLeavesOutAnExpiredRow() async throws {
        let clock = Clock(start)
        let store = makeStore(clock)
        await capture(store, "soon", expiresAfter: 10)
        await capture(store, "forever", expiresAfter: nil)
        let before = try await store.unreadCount(companyID: company)
        clock.set(start.addingTimeInterval(20))
        let after = try await store.unreadCount(companyID: company)
        #expect(before == 2)
        #expect(after == 1)
    }

    @Test
    func theTypesScopeAndTheExpiryApplyTogether() async throws {
        let clock = Clock(start)
        let store = makeStore(clock)
        await capture(store, "push-expired", expiresAfter: 10)
        await capture(store, "push-live", expiresAfter: nil)
        await capture(store, "coupon-live", expiresAfter: nil, unknownType: "coupon")
        clock.set(start.addingTimeInterval(20))
        let push = InboxTypeScope(named: ["push"], includeUnknown: false)
        let page = try await store.page(companyID: company, limit: 10, after: nil, types: push)
        #expect(page.messages.map(\.id) == ["push-live"])
    }

    // MARK: Change signal

    @Test
    func removingExpiredMessagesPostsTheChangeSignalOnceAndNothingElseDoes() async throws {
        let clock = Clock(start)
        let signal = RecordingInboxChangeSignal()
        let store = makeStore(clock, signal: signal)
        await capture(store, "a", expiresAfter: 10)
        await capture(store, "b", expiresAfter: 10)
        await capture(store, "forever", expiresAfter: nil)

        let beforeRead = signal.postCount
        _ = try await ids(store)
        #expect(signal.postCount == beforeRead, "nothing expired, so no signal")

        clock.set(start.addingTimeInterval(10))
        _ = try await ids(store)
        #expect(signal.postCount == beforeRead + 1, "two rows removed, one signal")

        _ = try await ids(store)
        #expect(signal.postCount == beforeRead + 1, "a second read finds nothing to remove")
    }

    // MARK: Retention

    @Test
    func anExpiredMessageDoesNotCountAgainstTheRetentionLimit() async throws {
        let clock = Clock(start)
        let store = makeStore(clock, maxMessages: 3)
        await capture(store, "oldest", expiresAfter: nil, sentAfterBase: 1)
        await capture(store, "expiring", expiresAfter: 10, sentAfterBase: 2)
        await capture(store, "newer", expiresAfter: nil, sentAfterBase: 3)

        clock.set(start.addingTimeInterval(20))
        await capture(store, "newest", expiresAfter: nil, sentAfterBase: 4)

        let found = try await ids(store)
        #expect(found == ["newest", "newer", "oldest"], "the expired one went first, so the oldest valid one stays")
    }
}

#endif
