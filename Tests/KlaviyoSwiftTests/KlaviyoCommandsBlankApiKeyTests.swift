//
//  KlaviyoCommandsBlankApiKeyTests.swift
//  KlaviyoSwiftTests
//
//  `initialize` ignores an empty or whitespace-only API key: it logs an error and changes nothing.
//

@testable import KlaviyoCore
@testable import KlaviyoSwift
import Combine
import Foundation
import XCTest

@MainActor
final class KlaviyoCommandsBlankApiKeyTests: KlaviyoBaseTestCase {
    private static let blankKeys = ["", " ", " \n\t "]
    private static let errorMessage = "Ignored initialize: the API key is blank"

    private var spyQueue: SpyRequestQueue!
    private var allLoggedErrors: [String] = []
    private var loggedErrors: [String] { allLoggedErrors.filter { $0 == Self.errorMessage } }

    override func setUp() async throws {
        try await super.setUp()
        LifecycleState.shared.reset()
        spyQueue = SpyRequestQueue()
        klaviyoSwiftEnvironment.requestQueue = spyQueue
        environment.appLifeCycle.lifeCycleEvents = {
            Empty<LifeCycleEvents, Never>().eraseToAnyPublisher()
        }
        allLoggedErrors = []
        environment.logger = LoggerClient { [weak self] message in self?.allLoggedErrors.append(message) }
    }

    private func seedInitializedCompany(apiKey: String) async -> (anonymousId: String, pushToken: PushTokenData) {
        let anonymousId = "anon-\(apiKey)"
        let tokenData = PushTokenData(
            pushToken: "token-\(apiKey)",
            pushEnablement: .authorized,
            pushBackground: .available,
            deviceData: DeviceMetadata(context: environment.appContextInfo())
        )
        SDKConfigStore.shared.update(KlaviyoConfig(apiKey: apiKey))
        IdentityStore.shared.update(ProfileData(email: "a@example.com", anonymousId: anonymousId))
        IdentityStore.shared.updatePushToken(tokenData)
        LifecycleState.shared.beginInitializing()
        await KlaviyoCommands.completeInitialization(apiKey: apiKey)
        return (anonymousId, tokenData)
    }

    func testBlankFirstCallLogsAndChangesNothing() async throws {
        let readQueue = seedTestQueueStore()

        for apiKey in Self.blankKeys {
            KlaviyoCommands.initialize(apiKey)
        }

        XCTAssertEqual(loggedErrors, Array(repeating: Self.errorMessage, count: Self.blankKeys.count))
        XCTAssertNil(SDKConfigStore.shared.current.apiKey)
        XCTAssertEqual(LifecycleState.shared.current, .uninitialized)
        XCTAssertTrue(readQueue().isEmpty)
        let flushCount = await spyQueue.getFlushNowCount()
        XCTAssertEqual(flushCount, 0)
    }

    func testBlankAfterGoodKeepsKeyIdentityTokenAndQueue() async throws {
        let seeded = await seedInitializedCompany(apiKey: "good-key")
        let readQueue = seedTestQueueStore()
        let identityBefore = IdentityStore.shared.current

        for apiKey in Self.blankKeys {
            KlaviyoCommands.initialize(apiKey)
        }

        XCTAssertEqual(loggedErrors.count, Self.blankKeys.count)
        XCTAssertEqual(SDKConfigStore.shared.current.apiKey, "good-key")
        XCTAssertEqual(LifecycleState.shared.current, .initialized)
        XCTAssertEqual(IdentityStore.shared.current, identityBefore)
        XCTAssertEqual(IdentityStore.shared.current.anonymousId, seeded.anonymousId)
        XCTAssertEqual(IdentityStore.shared.pushToken?.pushToken, seeded.pushToken.pushToken)
        XCTAssertTrue(readQueue().isEmpty, "a blank key must not enqueue an unregister or re-register")
        try await Task.sleep(nanoseconds: 50_000_000)
        let flushCount = await spyQueue.getFlushNowCount()
        XCTAssertEqual(flushCount, 0)
    }

    func testGoodCallAfterBlankInitializes() async throws {
        KlaviyoCommands.initialize(" ")
        XCTAssertEqual(LifecycleState.shared.current, .uninitialized)

        await callInitializeAndAwaitTail(apiKey: "good-key")

        XCTAssertEqual(loggedErrors, [Self.errorMessage])
        XCTAssertEqual(SDKConfigStore.shared.current.apiKey, "good-key")
        XCTAssertEqual(LifecycleState.shared.current, .initialized)
    }

    func testNonBlankKeyIsPassedThroughUntrimmed() async throws {
        await callInitializeAndAwaitTail(apiKey: " good-key ")

        XCTAssertTrue(loggedErrors.isEmpty)
        XCTAssertEqual(SDKConfigStore.shared.current.apiKey, " good-key ")
    }

    func testGeofenceBootstrapWithBlankKeyDoesNothing() async throws {
        let event = Event(name: .customEvent("geofence"), properties: nil)

        GeofenceEventDispatch.dispatch(event: event, apiKey: " ")

        XCTAssertEqual(loggedErrors, [Self.errorMessage])
        XCTAssertNil(SDKConfigStore.shared.current.apiKey)
        XCTAssertEqual(LifecycleState.shared.current, .uninitialized)
    }

    func testPublicInitializeWithBlankKeyLogsOnceAndSkipsSideEffects() async throws {
        var injectCount = 0
        klaviyoSwiftEnvironment.injectNotificationDelegate = { injectCount += 1 }
        let seeded = await seedInitializedCompany(apiKey: "good-key")
        let readQueue = seedTestQueueStore()

        let sdk = KlaviyoSDK()
        sdk.initialize(with: "")
        sdk.initialize(with: " \n")
        try await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertEqual(loggedErrors, [Self.errorMessage, Self.errorMessage], "one error per call")
        XCTAssertEqual(injectCount, 0)
        XCTAssertEqual(SDKConfigStore.shared.current.apiKey, "good-key")
        XCTAssertEqual(IdentityStore.shared.pushToken?.pushToken, seeded.pushToken.pushToken)
        XCTAssertTrue(readQueue().isEmpty)
    }

    private func callInitializeAndAwaitTail(apiKey: String) async {
        KlaviyoCommands.initialize(apiKey)
        await KlaviyoCommands.completeInitialization(apiKey: apiKey)
    }
}
