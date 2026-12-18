//
//  ProfilePropertyBufferTests.swift
//  KlaviyoSwiftTests
//
//  Created by Isobelle Lim on 9/11/26.
//

@testable import KlaviyoCore
@_spi(KlaviyoPrivate) @testable import KlaviyoSwift
import XCTest

final class ProfilePropertyBufferTests: XCTestCase {
    private var getRequests: () -> [KlaviyoRequest] = { [] }

    override func setUp() {
        super.setUp()
        environment = KlaviyoEnvironment.test()
        resetCanonicalCoreStores()
        UnattributedBuffer.shared.reset()
        // Wire a spy QueueStore so we can observe enqueued requests without disk I/O.
        getRequests = seedTestQueueStore()
        // Ensure the buffer itself is empty before each test.
        ProfilePropertyBuffer.shared.reset()
        // `flushIntoQueue` is a post-init operation (driven by the RequestQueue drain loop), so run
        // these as post-init — otherwise `RequestEnqueuer.route` gates the profile path to a buffer.
        LifecycleState.shared.reset()
        markSessionInitialized()
    }

    override func tearDown() {
        ProfilePropertyBuffer.shared.reset()
        resetCanonicalCoreStores()
        UnattributedBuffer.shared.reset()
        LifecycleState.shared.reset()
        environment = KlaviyoEnvironment.test()
        super.tearDown()
    }

    // MARK: - No-op when empty

    func testFlushWithEmptyBufferEnqueuesNothing() async {
        SDKConfigStore.shared.update(KlaviyoConfig(apiKey: "pk-test"))
        await ProfilePropertyBuffer.shared.flushIntoQueue()
        XCTAssertEqual(getRequests().count, 0, "empty buffer must not enqueue any request")
    }

    // MARK: - Profile path (no push token)

    func testStageAndFlushEnqueuesOneCreateProfileRequest() async {
        SDKConfigStore.shared.update(KlaviyoConfig(apiKey: "pk-test"))
        IdentityStore.shared.mutate {
            $0.email = "ada@example.com"
            $0.anonymousId = "anon-42"
        }

        ProfilePropertyBuffer.shared.stage(.firstName, KlaviyoAnyEncodable("Ada"))
        ProfilePropertyBuffer.shared.stage(.lastName, KlaviyoAnyEncodable("Lovelace"))

        await ProfilePropertyBuffer.shared.flushIntoQueue()

        let requests = getRequests()
        XCTAssertEqual(requests.count, 1, "exactly one request must be enqueued")

        guard case let .createProfile(apiKey, payload) = requests[0].endpoint else {
            return XCTFail("expected .createProfile endpoint, got \(requests[0].endpoint)")
        }
        XCTAssertEqual(apiKey, "pk-test")
        XCTAssertEqual(payload.data.attributes.email, "ada@example.com")
        XCTAssertEqual(payload.data.attributes.anonymousId, "anon-42")
        XCTAssertEqual(payload.data.attributes.firstName, "Ada")
        XCTAssertEqual(payload.data.attributes.lastName, "Lovelace")
    }

    func testStagedCustomPropertiesFoldedIntoCreateProfile() async {
        SDKConfigStore.shared.update(KlaviyoConfig(apiKey: "pk-test"))
        IdentityStore.shared.mutate { $0.anonymousId = "anon-1" }

        ProfilePropertyBuffer.shared.stage(.custom(customKey: "plan"), KlaviyoAnyEncodable("premium"))

        await ProfilePropertyBuffer.shared.flushIntoQueue()

        let requests = getRequests()
        XCTAssertEqual(requests.count, 1)
        guard case let .createProfile(_, payload) = requests[0].endpoint else {
            return XCTFail("expected .createProfile endpoint")
        }
        let props = payload.data.attributes.properties.value as? [String: Any]
        XCTAssertEqual(props?["plan"] as? String, "premium")
    }

    func testCanonicalIdentityIsUsedNotStaleSnapshot() async {
        SDKConfigStore.shared.update(KlaviyoConfig(apiKey: "pk-test"))
        // Set identity AFTER staging to verify flush reads from IdentityStore, not a stale copy.
        ProfilePropertyBuffer.shared.stage(.firstName, KlaviyoAnyEncodable("Charles"))
        IdentityStore.shared.mutate {
            $0.email = "charles@example.com"
            $0.anonymousId = "anon-99"
        }

        await ProfilePropertyBuffer.shared.flushIntoQueue()

        let requests = getRequests()
        XCTAssertEqual(requests.count, 1)
        guard case let .createProfile(_, payload) = requests[0].endpoint else {
            return XCTFail("expected .createProfile endpoint")
        }
        XCTAssertEqual(payload.data.attributes.email, "charles@example.com")
        XCTAssertEqual(payload.data.attributes.anonymousId, "anon-99")
        XCTAssertEqual(payload.data.attributes.firstName, "Charles")
    }

    // MARK: - Buffer cleared after flush

    func testBufferIsClearedAfterFlush() async {
        SDKConfigStore.shared.update(KlaviyoConfig(apiKey: "pk-test"))
        IdentityStore.shared.mutate { $0.anonymousId = "anon-1" }

        ProfilePropertyBuffer.shared.stage(.firstName, KlaviyoAnyEncodable("Flush"))

        await ProfilePropertyBuffer.shared.flushIntoQueue()
        // First flush: 1 request
        XCTAssertEqual(getRequests().count, 1)

        // Second flush with no new staged props: must be a no-op
        await ProfilePropertyBuffer.shared.flushIntoQueue()
        XCTAssertEqual(getRequests().count, 1, "second flush on cleared buffer must not enqueue again")
    }

    // MARK: - Push-token path

    func testFlushWithPushTokenEnqueuesRegisterPushToken() async {
        SDKConfigStore.shared.update(KlaviyoConfig(apiKey: "pk-test"))
        IdentityStore.shared.mutate {
            $0.email = "grace@example.com"
            $0.anonymousId = "anon-7"
        }
        IdentityStore.shared.updatePushToken(PushTokenData(
            pushToken: "device-abc",
            pushEnablement: .authorized,
            pushBackground: .available,
            deviceData: .init(context: environment.appContextInfo())
        ))

        ProfilePropertyBuffer.shared.stage(.firstName, KlaviyoAnyEncodable("Grace"))
        ProfilePropertyBuffer.shared.stage(.lastName, KlaviyoAnyEncodable("Hopper"))

        await ProfilePropertyBuffer.shared.flushIntoQueue()

        let requests = getRequests()
        XCTAssertEqual(requests.count, 1, "exactly one request for push-token path")

        guard case let .registerPushToken(apiKey, payload) = requests[0].endpoint else {
            return XCTFail("expected .registerPushToken endpoint, got \(requests[0].endpoint)")
        }
        XCTAssertEqual(apiKey, "pk-test")
        XCTAssertEqual(payload.data.attributes.token, "device-abc")
        // Structured attributes must be folded into the embedded profile.
        let embeddedProfile = payload.data.attributes.profile.data.attributes
        XCTAssertEqual(embeddedProfile.email, "grace@example.com")
        XCTAssertEqual(embeddedProfile.firstName, "Grace")
        XCTAssertEqual(embeddedProfile.lastName, "Hopper")
    }

    func testFlushWithPushTokenClearsBuffer() async {
        SDKConfigStore.shared.update(KlaviyoConfig(apiKey: "pk-test"))
        IdentityStore.shared.mutate { $0.anonymousId = "anon-1" }
        IdentityStore.shared.updatePushToken(PushTokenData(
            pushToken: "device-abc",
            pushEnablement: .authorized,
            pushBackground: .available,
            deviceData: .init(context: environment.appContextInfo())
        ))

        ProfilePropertyBuffer.shared.stage(.firstName, KlaviyoAnyEncodable("Staged"))
        await ProfilePropertyBuffer.shared.flushIntoQueue()
        XCTAssertEqual(getRequests().count, 1)

        // Second flush — buffer must be empty.
        await ProfilePropertyBuffer.shared.flushIntoQueue()
        XCTAssertEqual(getRequests().count, 1, "buffer must be cleared after push-token flush")
    }

    // MARK: - Location fold

    func testLocationPropertiesFoldedCorrectly() async {
        SDKConfigStore.shared.update(KlaviyoConfig(apiKey: "pk-test"))
        IdentityStore.shared.mutate { $0.anonymousId = "anon-1" }

        ProfilePropertyBuffer.shared.stage(.city, KlaviyoAnyEncodable("Boston"))
        ProfilePropertyBuffer.shared.stage(.country, KlaviyoAnyEncodable("USA"))
        ProfilePropertyBuffer.shared.stage(.zip, KlaviyoAnyEncodable("02101"))

        await ProfilePropertyBuffer.shared.flushIntoQueue()

        let requests = getRequests()
        XCTAssertEqual(requests.count, 1)
        guard case let .createProfile(_, payload) = requests[0].endpoint else {
            return XCTFail("expected .createProfile endpoint")
        }
        let location = payload.data.attributes.location
        XCTAssertNotNil(location, "location must be present after staging location props")
        XCTAssertEqual(location?.city, "Boston")
        XCTAssertEqual(location?.country, "USA")
        XCTAssertEqual(location?.zip, "02101")
    }

    func testTimezoneFoldedIntoLocationOverridingDeviceDefault() async {
        SDKConfigStore.shared.update(KlaviyoConfig(apiKey: "pk-test"))
        IdentityStore.shared.mutate { $0.anonymousId = "anon-1" }

        ProfilePropertyBuffer.shared.stage(.timezone, KlaviyoAnyEncodable("America/New_York"))

        await ProfilePropertyBuffer.shared.flushIntoQueue()

        let requests = getRequests()
        XCTAssertEqual(requests.count, 1)
        guard case let .createProfile(_, payload) = requests[0].endpoint else {
            return XCTFail("expected .createProfile endpoint")
        }
        XCTAssertEqual(payload.data.attributes.location?.timezone, "America/New_York")
        let properties = payload.data.attributes.properties.value as? [String: Any] ?? [:]
        XCTAssertNil(properties["timezone"], "timezone must not be sent as a custom property")
    }

    func testTimezoneFoldedIntoTokenRequestLocation() async {
        SDKConfigStore.shared.update(KlaviyoConfig(apiKey: "pk-test"))
        IdentityStore.shared.mutate { $0.anonymousId = "anon-1" }
        IdentityStore.shared.updatePushToken(PushTokenData(
            pushToken: "device-abc",
            pushEnablement: .authorized,
            pushBackground: .available,
            deviceData: .init(context: environment.appContextInfo())
        ))

        ProfilePropertyBuffer.shared.stage(.timezone, KlaviyoAnyEncodable("Europe/London"))

        await ProfilePropertyBuffer.shared.flushIntoQueue()

        let requests = getRequests()
        XCTAssertEqual(requests.count, 1)
        guard case let .registerPushToken(_, payload) = requests[0].endpoint else {
            return XCTFail("expected .registerPushToken endpoint, got \(requests[0].endpoint)")
        }
        let embeddedProfile = payload.data.attributes.profile.data.attributes
        XCTAssertEqual(embeddedProfile.location?.timezone, "Europe/London")
        let properties = embeddedProfile.properties.value as? [String: Any] ?? [:]
        XCTAssertNil(properties["timezone"], "timezone must not be sent as a custom property")
    }

    // MARK: - No-op without apiKey

    func testFlushWithoutApiKeyIsNoOp() async {
        // No SDKConfigStore.shared.update — apiKey is nil.
        IdentityStore.shared.mutate { $0.anonymousId = "anon-1" }
        ProfilePropertyBuffer.shared.stage(.firstName, KlaviyoAnyEncodable("Nobody"))

        await ProfilePropertyBuffer.shared.flushIntoQueue()

        XCTAssertEqual(getRequests().count, 0, "no request must be enqueued when apiKey is absent")

        // The staged property is retained (not dropped): once an apiKey arrives, a re-flush ships it.
        SDKConfigStore.shared.update(KlaviyoConfig(apiKey: "pk-test"))
        await ProfilePropertyBuffer.shared.flushIntoQueue()

        let requests = getRequests()
        XCTAssertEqual(requests.count, 1, "the retained property must flush once an apiKey is set")
        guard case let .createProfile(_, payload) = requests[0].endpoint else {
            return XCTFail("expected .createProfile endpoint, got \(requests[0].endpoint)")
        }
        XCTAssertEqual(
            payload.data.attributes.firstName, "Nobody",
            "the property staged before the apiKey was set must survive to the flushed payload"
        )
    }

    // MARK: - Stage from multiple callers (thread safety smoke test)

    func testConcurrentStagesDontLoseUpdates() async {
        SDKConfigStore.shared.update(KlaviyoConfig(apiKey: "pk-test"))
        IdentityStore.shared.mutate { $0.anonymousId = "anon-1" }

        // Stage many distinct keys from genuinely concurrent threads. The `NSLock` is the
        // thread-safety boundary under test: without it the shared dict would race and drop
        // entries. `concurrentPerform` blocks until every stage completes, so the flush below
        // sees the full set.
        let count = 200
        DispatchQueue.concurrentPerform(iterations: count) { index in
            ProfilePropertyBuffer.shared.stage(
                .custom(customKey: "k\(index)"),
                KlaviyoAnyEncodable("v\(index)")
            )
        }

        await ProfilePropertyBuffer.shared.flushIntoQueue()

        guard case let .createProfile(_, payload) = getRequests().first?.endpoint else {
            return XCTFail("expected .createProfile endpoint")
        }
        let props = payload.data.attributes.properties.value as? [String: Any]
        // Every concurrently-staged property must survive — none dropped by a lost update.
        for index in 0..<count {
            XCTAssertEqual(props?["k\(index)"] as? String, "v\(index)", "property k\(index) was lost")
        }
    }

    // MARK: - Reset clears staged properties

    // Regression guard: staged properties must NOT survive a profile reset (resetProfile / company
    // switch / profile-clobber). `KlaviyoCommands.resetProfile()` clears the buffer; without
    // that, staged properties leak onto the next identity on the following flush.
    func testResetProfileDropsStagedProperties() async {
        SDKConfigStore.shared.update(KlaviyoConfig(apiKey: "pk-test"))
        IdentityStore.shared.mutate { $0.anonymousId = "anon-1" }
        ProfilePropertyBuffer.shared.stage(.firstName, KlaviyoAnyEncodable("Ghost"))

        // Reset the profile — this must drop the staged property.
        KlaviyoCommands.resetProfile()

        // A drain now finds an empty buffer, so nothing carrying the staged property is enqueued.
        await ProfilePropertyBuffer.shared.flushIntoQueue()
        XCTAssertTrue(
            getRequests().isEmpty,
            "staged properties must be cleared on reset, not leak onto the next identity"
        )
    }
}
