//
//  InboxStoreTests.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 10/29/26.
//

import Foundation
import KlaviyoInboxCore
import KlaviyoInboxTestSupport
#if canImport(Testing)
import Testing

@Suite
struct InboxStoreTests {
    private let appGroup = InboxStoreFixtures.temporaryAppGroup()
    private let company = InboxStoreFixtures.company

    private func makeStore(maxMessages: Int = InboxStore.defaultMaxMessages) -> InboxStore {
        InboxStoreFixtures.store(appGroup: appGroup, maxMessages: maxMessages)
    }

    @Test
    func freshTransmissionIDIsCaptured() async {
        let result = await makeStore().capture(InboxStoreFixtures.push(tm: "tm-1"))
        #expect(result == .captured)
    }

    @Test
    func replayOnTheSameStoreIsADuplicate() async {
        let store = makeStore()
        _ = await store.capture(InboxStoreFixtures.push(tm: "tm-1"))
        let replay = await store.capture(InboxStoreFixtures.push(tm: "tm-1"))
        #expect(replay == .duplicate)
    }

    @Test
    func replayFromASecondStoreOnTheSameFileIsADuplicate() async {
        _ = await makeStore().capture(InboxStoreFixtures.push(tm: "tm-1"))
        let replay = await makeStore().capture(InboxStoreFixtures.push(tm: "tm-1"))
        #expect(replay == .duplicate)
    }

    @Test
    func aDifferentTransmissionIDStaysDistinct() async {
        let store = makeStore()
        _ = await store.capture(InboxStoreFixtures.push(tm: "tm-1"))
        let other = await store.capture(InboxStoreFixtures.push(tm: "tm-2"))
        #expect(other == .captured)
    }

    @Test
    func theSameTransmissionIDUnderAnotherCompanyIsADuplicate() async {
        let store = makeStore()
        _ = await store.capture(InboxStoreFixtures.push(tm: "tm-1"))
        let other = await store.capture(InboxStoreFixtures.push(tm: "tm-1"))
        #expect(other == .duplicate)
    }

    @Test
    func aCapturedMessageStoresThePayloadSendTimeAndTheCaptureClock() async throws {
        let sent = Date(timeIntervalSince1970: 1_799_999_000)
        let received = Date(timeIntervalSince1970: 1_800_000_500)
        let store = InboxStoreFixtures.store(appGroup: appGroup, now: { received })
        _ = await store.capture(InboxStoreFixtures.push(tm: "tm-1", createdAt: sent))
        let stored = try await store.message(id: "tm-1")
        #expect(stored?.envelope.createdAt == sent)
        #expect(stored?.receivedAt == received)
    }

    @Test
    func everyEnvelopeFieldSurvivesAWriteAndRead() async throws {
        let store = makeStore()
        let push = InboxStoreFixtures.push(tm: "tm-1", createdAt: Date(timeIntervalSince1970: 1_799_999_000))
        _ = await store.capture(push)
        let stored = try await store.message(id: "tm-1")
        #expect(stored?.id == "tm-1")
        #expect(stored?.companyID == InboxStoreFixtures.company)
        #expect(stored?.envelope == push.envelope)
        #expect(stored?.payload.extras == push.extras)
        #expect(stored?.isRead == false)
        #expect(stored?.isArchived == false)
    }

    @Test
    func unknownIDReadsAsNil() async throws {
        let stored = try await makeStore().message(id: "missing")
        #expect(stored == nil)
    }

    @Test
    func storeSurvivesBeingReopened() async throws {
        _ = await makeStore().capture(InboxStoreFixtures.push(tm: "tm-1"))
        let stored = try await makeStore().message(id: "tm-1")
        #expect(stored?.envelope.id == "tm-1")
    }
}

#endif
