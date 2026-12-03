//
//  InboxStoreStateTests.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 11/4/26.
//

@testable import KlaviyoInboxCore
import CoreData
import Foundation
import KlaviyoInboxTestSupport
#if canImport(Testing)
import Testing

/// A value shared with the `@Sendable` clock closure, guarded by a lock.
private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) { self.value = value }

    func withValue<Result>(_ body: (inout Value) -> Result) -> Result {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}

@Suite
struct InboxStoreStateTests {
    private let appGroup = InboxStoreFixtures.temporaryAppGroup()
    private let company = InboxStoreFixtures.company

    private let firstChange = InboxStoreFixtures.baseDate.addingTimeInterval(100)
    private let secondChange = InboxStoreFixtures.baseDate.addingTimeInterval(200)

    /// A clock that returns each of `dates` in turn, then the last one again.
    private func clock(_ dates: Date...) -> @Sendable () -> Date {
        let remaining = LockedBox(dates)
        return { remaining.withValue { $0.count > 1 ? $0.removeFirst() : $0[0] } }
    }

    /// Seeds the message on one store, then returns a second store on the same file whose clock is `now`,
    /// so a test's clock is spent only on the changes it makes, not on the capture's `receivedAt`.
    private func makeStoreWithMessage(
        _ id: String = "tm-1",
        now: @escaping @Sendable () -> Date = { Date() }
    ) async -> InboxStore {
        await InboxStoreFixtures.capture(InboxStoreFixtures.store(appGroup: appGroup), id, sentAfterBase: 1)
        return InboxStoreFixtures.store(appGroup: appGroup, now: now)
    }

    @Test
    func receivedAtNeverChangesWhenAMessageIsReadArchivedOrReplayed() async throws {
        let store = await makeStoreWithMessage(now: clock(firstChange, secondChange))
        let receivedAt = try await store.message(id: "tm-1")?.receivedAt
        _ = try await store.setRead(true, id: "tm-1", companyID: company)
        _ = try await store.setArchived(true, id: "tm-1", companyID: company)
        _ = await store.capture(InboxStoreFixtures.push(tm: "tm-1"))
        let message = try await store.message(id: "tm-1")
        #expect(message?.receivedAt == receivedAt)
        #expect(message?.envelope.createdAt == InboxStoreFixtures.baseDate.addingTimeInterval(1))
        #expect(message?.updatedAt != nil)
    }

    @Test
    func markingAMessageReadSetsItReadAndReportsAChange() async throws {
        let store = await makeStoreWithMessage()
        let changed = try await store.setRead(true, id: "tm-1", companyID: company)
        let message = try await store.message(id: "tm-1")
        #expect(changed == .changed)
        #expect(message?.isRead == true)
    }

    @Test
    func markingAReadMessageUnreadClearsItsReadState() async throws {
        let store = await makeStoreWithMessage()
        try await store.setRead(true, id: "tm-1", companyID: company)
        let changed = try await store.setRead(false, id: "tm-1", companyID: company)
        let message = try await store.message(id: "tm-1")
        #expect(changed == .changed)
        #expect(message?.isRead == false)
    }

    @Test
    func archivingAndUnarchivingToggleOnlyTheArchivedState() async throws {
        let store = await makeStoreWithMessage()
        try await store.setArchived(true, id: "tm-1", companyID: company)
        let archived = try await store.message(id: "tm-1")
        try await store.setArchived(false, id: "tm-1", companyID: company)
        let unarchived = try await store.message(id: "tm-1")
        #expect(archived?.isArchived == true)
        #expect(archived?.isRead == false)
        #expect(unarchived?.isArchived == false)
    }

    @Test
    func readAndArchivedAreIndependent() async throws {
        let store = await makeStoreWithMessage()
        try await store.setRead(true, id: "tm-1", companyID: company)
        try await store.setArchived(true, id: "tm-1", companyID: company)
        try await store.setRead(false, id: "tm-1", companyID: company)
        let message = try await store.message(id: "tm-1")
        #expect(message?.isRead == false)
        #expect(message?.isArchived == true)
    }

    @Test
    func readAndArchivedTimestampsTrackTheStateColumns() async throws {
        let store = await makeStoreWithMessage(now: clock(firstChange, secondChange))
        try await store.setRead(true, id: "tm-1", companyID: company)
        let read = try await store.message(id: "tm-1")
        try await store.setArchived(true, id: "tm-1", companyID: company)
        try await store.setRead(false, id: "tm-1", companyID: company)
        let unreadButArchived = try await store.message(id: "tm-1")
        try await store.setArchived(false, id: "tm-1", companyID: company)
        let neither = try await store.message(id: "tm-1")
        #expect(read?.state.readAt == firstChange)
        #expect(read?.state.dismissedAt == nil)
        #expect(unreadButArchived?.state.readAt == nil)
        #expect(unreadButArchived?.state.dismissedAt == secondChange)
        #expect(neither?.state.dismissedAt == nil, "clearing the last state clears updatedAt with it")
        #expect(neither?.updatedAt == nil)
    }

    // MARK: - Updated-at timestamp

    @Test
    func aNewMessageHasNoUpdatedAtAndNoExpiry() async throws {
        let store = await makeStoreWithMessage()
        let message = try await store.message(id: "tm-1")
        #expect(message?.updatedAt == nil)
        #expect(message?.envelope.expiresAt == nil)
    }

    @Test
    func changingReadStampsUpdatedAt() async throws {
        let store = await makeStoreWithMessage(now: clock(firstChange))
        try await store.setRead(true, id: "tm-1", companyID: company)
        let message = try await store.message(id: "tm-1")
        #expect(message?.updatedAt == firstChange)
    }

    @Test
    func changingArchivedStampsUpdatedAt() async throws {
        let store = await makeStoreWithMessage(now: clock(firstChange))
        try await store.setArchived(true, id: "tm-1", companyID: company)
        let message = try await store.message(id: "tm-1")
        #expect(message?.updatedAt == firstChange)
    }

    @Test
    func eachChangeRestampsUpdatedAt() async throws {
        let store = await makeStoreWithMessage(now: clock(firstChange, secondChange))
        try await store.setRead(true, id: "tm-1", companyID: company)
        let afterRead = try await store.message(id: "tm-1")
        try await store.setArchived(true, id: "tm-1", companyID: company)
        let afterArchive = try await store.message(id: "tm-1")
        #expect(afterRead?.updatedAt == firstChange)
        #expect(afterArchive?.updatedAt == secondChange)
    }

    /// Clearing a read that leaves no other state behind clears `updatedAt` with it, so "never changed"
    /// and "changed and changed back" look the same.
    @Test
    func changingReadBackClearsUpdatedAtWhenNothingElseIsSet() async throws {
        let store = await makeStoreWithMessage(now: clock(firstChange, secondChange))
        try await store.setRead(true, id: "tm-1", companyID: company)
        try await store.setRead(false, id: "tm-1", companyID: company)
        let message = try await store.message(id: "tm-1")
        #expect(message?.updatedAt == nil)
        #expect(message?.state.readAt == nil)
    }

    @Test
    func aNoOpChangeLeavesUpdatedAtAlone() async throws {
        let store = await makeStoreWithMessage(now: clock(firstChange, secondChange))
        try await store.setRead(true, id: "tm-1", companyID: company)
        let repeated = try await store.setRead(true, id: "tm-1", companyID: company)
        let message = try await store.message(id: "tm-1")
        #expect(repeated == .unchanged)
        #expect(message?.updatedAt == firstChange)
    }

    @Test
    func aNoOpOnAFreshMessageLeavesUpdatedAtNil() async throws {
        let store = await makeStoreWithMessage(now: clock(firstChange))
        let unchanged = try await store.setArchived(false, id: "tm-1", companyID: company)
        let message = try await store.message(id: "tm-1")
        #expect(unchanged == .unchanged)
        #expect(message?.updatedAt == nil)
    }

    @Test
    func aStateChangeNeverTouchesExpiresAt() async throws {
        let store = await makeStoreWithMessage(now: clock(firstChange))
        try await store.setRead(true, id: "tm-1", companyID: company)
        let message = try await store.message(id: "tm-1")
        #expect(message?.envelope.expiresAt == nil)
    }

    /// An expiry the server set survives a later read or archive change.
    @Test
    func aServerExpirySurvivesAStateChange() async throws {
        let store = await makeStoreWithMessage(now: clock(firstChange))
        let expiry = InboxStoreFixtures.baseDate.addingTimeInterval(86_400)
        var envelope = InboxStoreFixtures.envelope(id: "tm-1")
        envelope.expiresAt = expiry
        _ = try await store.upsert([envelope], companyID: company)

        let stored = try await store.message(id: "tm-1")
        try await store.setRead(true, id: "tm-1", companyID: company)
        try await store.setArchived(true, id: "tm-1", companyID: company)
        let afterChange = try await store.message(id: "tm-1")
        #expect(stored?.envelope.expiresAt == expiry)
        #expect(afterChange?.envelope.expiresAt == expiry)
    }

    /// `setState` runs inside a caller's transaction, so it must leave its change for the caller to save or
    /// roll back with the rest of its work.
    @Test
    func setStateLeavesTheChangeUncommittedForTheCaller() async throws {
        let store = await makeStoreWithMessage()
        let changed = try await store.perform { context in
            defer { context.reset() }
            let fetched = try InboxStore.object(id: "tm-1", companyID: company, in: context)
            let object = try #require(fetched)
            let changed = object.setState(true, for: .read, at: InboxStoreFixtures.baseDate)
            context.rollback()
            return changed
        }
        #expect(changed)
        let message = try await store.message(id: "tm-1")
        #expect(message?.isRead == false)
    }

    @Test
    func setStateStampsUpdatedAtOnlyOnAChange() async throws {
        let store = await makeStoreWithMessage()
        let date = InboxStoreFixtures.baseDate
        let results = try await store.perform { context in
            defer { context.reset() }
            let fetched = try InboxStore.object(id: "tm-1", companyID: company, in: context)
            let object = try #require(fetched)
            let noOp = object.setState(false, for: .archived, at: date)
            let afterNoOp = object.value(forKey: InboxStoreModel.Columns.updatedAt) as? Date
            let first = object.setState(true, for: .archived, at: date)
            let repeated = object.setState(true, for: .archived, at: date.addingTimeInterval(60))
            let stamp = object.value(forKey: InboxStoreModel.Columns.updatedAt) as? Date
            return (noOp, afterNoOp, first, repeated, stamp)
        }
        #expect(!results.0)
        #expect(results.1 == nil)
        #expect(results.2)
        #expect(!results.3)
        #expect(results.4 == date)
    }

    @Test
    func applyingAStateTheMessageAlreadyHasChangesNothing() async throws {
        let store = await makeStoreWithMessage()
        let unreadAgain = try await store.setRead(false, id: "tm-1", companyID: company)
        let unarchivedAgain = try await store.setArchived(false, id: "tm-1", companyID: company)
        try await store.setRead(true, id: "tm-1", companyID: company)
        let readAgain = try await store.setRead(true, id: "tm-1", companyID: company)
        // The message exists, so it is reported as unchanged and not as missing.
        #expect(unreadAgain == .unchanged)
        #expect(unarchivedAgain == .unchanged)
        #expect(readAgain == .unchanged)
        #expect(readAgain.messageExists)
    }

    @Test
    func anUnknownMessageChangesNothing() async throws {
        let store = await makeStoreWithMessage()
        let update = try await store.setRead(true, id: "missing", companyID: company)
        #expect(update == .missing)
        #expect(!update.messageExists)
    }

    @Test
    func aStateChangeIsVisibleToAnotherStoreOnTheSameAppGroup() async throws {
        let store = await makeStoreWithMessage()
        try await store.setArchived(true, id: "tm-1", companyID: company)
        let other = InboxStoreFixtures.store(appGroup: appGroup)
        let message = try await other.message(id: "tm-1")
        #expect(message?.isArchived == true)
    }

    @Test
    func replayingACapturedPushKeepsTheMessageState() async throws {
        let store = await makeStoreWithMessage()
        try await store.setRead(true, id: "tm-1", companyID: company)
        try await store.setArchived(true, id: "tm-1", companyID: company)
        let replay = await InboxStoreFixtures.capture(store, "tm-1", sentAfterBase: 1)
        let message = try await store.message(id: "tm-1")
        #expect(replay == .duplicate)
        #expect(message?.isRead == true)
        #expect(message?.isArchived == true)
    }

    @Test
    func aMessageOfAnotherCompanyIsLeftAlone() async throws {
        let store = await makeStoreWithMessage()
        let changed = try await store.setRead(true, id: "tm-1", companyID: "XyZ789")
        let message = try await store.message(id: "tm-1")
        #expect(changed == .missing)
        #expect(message?.isRead == false)
    }
}

#endif
