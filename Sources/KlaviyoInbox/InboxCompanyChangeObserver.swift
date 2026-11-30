//
//  InboxCompanyChangeObserver.swift
//  klaviyo-swift-sdk
//

import Foundation
import KlaviyoCore
import KlaviyoInboxCore

/// Posts the inbox change signal when the company ID (API key) changes, so a host that is showing the
/// previous company's messages hears ``MobileInbox/changes`` and fetches again. The SDK only signals. The
/// refresh stays with the host.
///
/// It starts the first time the app reads ``KlaviyoSDKModule/mobileInbox``. A host that never reads it has
/// no listener to tell. The Notification Service Extension never runs this: it links `KlaviyoInboxExtension`,
/// not this module. Its listeners, if any, only refetch on the signal, so the post is harmless there.
enum InboxCompanyChangeObserver {
    /// Starts the observer once per process. Safe to call from any thread and as often as needed.
    static func startIfNeeded() {
        _ = started
    }

    /// A `static let` initializer runs once, even under concurrent first access.
    private static let started: Bool = {
        // Subscribed here, before the task runs, so a change right after the first read is not missed.
        let apiKeys = SDKConfigStore.shared.stream().map(\.apiKey)
        Task.detached(priority: .utility) {
            await run(apiKeys: apiKeys, signal: DarwinInboxChangeSignal())
        }
        return true
    }()

    /// Posts once for every value of `apiKeys` that differs from the one before it. The first value is the
    /// key at subscription, not a change, so it only sets the baseline.
    static func run<Keys: AsyncSequence>(
        apiKeys: Keys,
        signal: some InboxChangeSignaling
    ) async where Keys.Element == String? {
        var previous: String??
        do {
            for try await apiKey in apiKeys {
                defer { previous = .some(apiKey) }
                if let previous, previous != apiKey {
                    signal.post()
                }
            }
        } catch {}
    }
}
