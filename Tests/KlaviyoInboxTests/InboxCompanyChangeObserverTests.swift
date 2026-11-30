//
//  InboxCompanyChangeObserverTests.swift
//  klaviyo-swift-sdk
//

@testable import KlaviyoInbox
import Foundation
import KlaviyoInboxTestSupport
#if canImport(Testing)
import Testing

struct InboxCompanyChangeObserverTests {
    /// Runs the observer over `keys` to the end and returns how many times it posted.
    private func posts(for keys: [String?]) async -> Int {
        let signal = RecordingInboxChangeSignal()
        await InboxCompanyChangeObserver.run(apiKeys: AsyncStream { continuation in
            keys.forEach { continuation.yield($0) }
            continuation.finish()
        }, signal: signal)
        return signal.postCount
    }

    @Test
    func theKeyAtSubscriptionIsABaselineNotAChange() async {
        #expect(await posts(for: ["AbC123"]) == 0)
    }

    @Test
    func aDifferentKeyPostsOnce() async {
        #expect(await posts(for: ["AbC123", "XyZ789"]) == 1)
    }

    @Test
    func theSameKeyAgainPostsNothing() async {
        #expect(await posts(for: ["AbC123", "AbC123", "AbC123"]) == 0)
    }

    @Test
    func eachSwitchPostsOnce() async {
        #expect(await posts(for: ["AbC123", "XyZ789", "XyZ789", "AbC123"]) == 2)
    }

    @Test
    func aKeyAppearingAfterNoneIsAChange() async {
        #expect(await posts(for: [nil, "AbC123"]) == 1)
    }
}

#endif
