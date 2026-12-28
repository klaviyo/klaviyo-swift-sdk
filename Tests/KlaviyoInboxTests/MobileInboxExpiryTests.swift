//
//  MobileInboxExpiryTests.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 12/11/26.
//

@testable import KlaviyoInbox
import Foundation
import KlaviyoInboxCore
import KlaviyoInboxTestSupport
#if canImport(Testing)
import Testing

/// What a host sees when a message expires: it is gone from pages, counts, clears and state changes.
@Suite
struct MobileInboxExpiryTests {
    private let appGroup = InboxStoreFixtures.temporaryAppGroup()
    private let company = InboxStoreFixtures.company
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var current: Date

        init(_ date: Date) { current = date }

        var date: Date {
            lock.lock()
            defer { lock.unlock() }
            return current
        }

        func advance(by seconds: TimeInterval) {
            lock.lock()
            current = current.addingTimeInterval(seconds)
            lock.unlock()
        }
    }

    /// An inbox with `expiring` (expires 10 s after `start`) and `forever` (never), both pushes.
    private func makeInbox() async -> (inbox: MobileInbox, clock: Clock) {
        let clock = Clock(start)
        let store = InboxStoreFixtures.store(appGroup: appGroup, now: { clock.date })
        for (id, expiry) in [("expiring", start.addingTimeInterval(10)), ("forever", Date?.none)] {
            var record = InboxStoreFixtures.record(tm: id)
            record.sentAt = InboxStoreFixtures.baseDate.addingTimeInterval(id == "forever" ? 2 : 1)
            record.expiresAt = expiry
            _ = await store.capture(record, companyID: company)
        }
        return (MobileInbox(store: store, companyID: { company }), clock)
    }

    @Test
    func anExpiredMessageLeavesPagesAndTheUnreadCount() async throws {
        let (inbox, clock) = await makeInbox()
        let before = try await inbox.fetchPage()
        let unreadBefore = try await inbox.fetchUnreadCount()
        clock.advance(by: 10)
        let after = try await inbox.fetchPage()
        let unreadAfter = try await inbox.fetchUnreadCount()
        #expect(before.messages.map(\.id) == ["forever", "expiring"])
        #expect(unreadBefore == 2)
        #expect(after.messages.map(\.id) == ["forever"])
        #expect(unreadAfter == 1)
    }

    @Test
    func clearAllDoesNotCountAnExpiredMessage() async throws {
        let (inbox, clock) = await makeInbox()
        clock.advance(by: 10)
        let removed = try await inbox.clearAll()
        #expect(removed == 1)
    }

    @Test
    func aBulkStateChangeDoesNotCountAnExpiredMessage() async throws {
        let (inbox, clock) = await makeInbox()
        clock.advance(by: 10)
        let changed = try await inbox.setMessageState(.read, matching: .allMessages)
        #expect(changed == 1)
    }

    @Test
    func aStateChangeForAnExpiredIDReportsNoSuchMessage() async throws {
        let (inbox, clock) = await makeInbox()
        clock.advance(by: 10)
        let single = try await inbox.setMessageState(.read, for: "expiring")
        let several = try await inbox.setMessageState(.read, for: ["expiring", "forever"])
        #expect(!single)
        #expect(several == 1)
    }

    @Test
    func aClickOnAnExpiredMessageIsNotTracked() async throws {
        let (inbox, clock) = await makeInbox()
        clock.advance(by: 10)
        let tracked = try await inbox.trackMessageClick(messageID: "expiring")
        #expect(!tracked)
    }
}

#endif
