@testable import KlaviyoCore
@testable import KlaviyoForms
import WebKit
import XCTest

@MainActor
final class InAppFormsRecoveryTests: XCTestCase {
    private var manager: IAFPresentationManager!

    override func setUp() async throws {
        environment = KlaviyoEnvironment.test()
        resetPresentationManagerStores()
        manager = IAFPresentationManager(viewController: nil)
        manager.fetchInitialAuthToken = { _ in nil }
        manager.makeViewController = { InertWebViewController(hosting: $0) }
        manager.indexHtmlFileUrl = Bundle.module.url(forResource: "IAFUnitTest", withExtension: "html")
    }

    override func tearDown() async throws {
        manager.destroyWebviewAndListeners()
        manager = nil
        resetPresentationManagerStores()
    }

    func testConfigurationNormalizesTimeoutAndReplayWithoutChangingSession() {
        for invalid in [0, -1, .infinity, -.infinity, .nan, .greatestFiniteMagnitude] as [TimeInterval] {
            XCTAssertNil(InAppFormsConfig(loadTimeout: invalid).loadTimeout)
        }
        XCTAssertEqual(InAppFormsConfig(loadTimeout: 2.5).loadTimeout, 2.5)
        XCTAssertNil(InAppFormsConfig().loadTimeout)
        for (input, expected) in [(-1.0, 0.0), (-.infinity, 0), (.infinity, 30), (31, 30), (.nan, 10)] {
            XCTAssertEqual(InAppFormsConfig(eventReplayWindow: input).eventReplayWindow, expected)
        }
        XCTAssertEqual(InAppFormsConfig(sessionTimeoutDuration: .infinity).sessionTimeoutDuration, .infinity)
    }
}

extension InAppFormsRecoveryTests {
    func testDuplicateReplayWindowAppliesToNextAttemptAndKeepsCurrentReplaySnapshot() async throws {
        EventBus.shared.reset()
        defer { EventBus.shared.reset() }
        manager.makeViewController = { HeldLifecycleWebViewController(hosting: $0) }
        EventBus.shared.publish(Event(name: .customEvent("before-register")))
        manager.initializeIAF(configuration: InAppFormsConfig(loadTimeout: 300, eventReplayWindow: 0))
        try await manager.createFormWebViewAndListen(apiKey: "company")
        let active = try XCTUnwrap(manager.viewController as? HeldLifecycleWebViewController)
        manager.initializeIAF(configuration: InAppFormsConfig(loadTimeout: 300, eventReplayWindow: 30))
        manager.handleFormEvent(.handShook)
        EventBus.shared.publish(Event(name: .customEvent("after-register")))
        await active.scripts.waitForScript(containing: "after-register")
        let activeEvents = active.scripts.evaluatedScripts.filter { $0.hasPrefix("dispatchProfileEvent(") }
        XCTAssertEqual(activeEvents.count, 1)
        XCTAssertTrue(activeEvents.first?.contains("after-register") == true)

        manager.tearDownFormWebView()
        try await manager.createFormWebViewAndListen(apiKey: "company")
        let next = try XCTUnwrap(manager.viewController as? HeldLifecycleWebViewController)
        manager.handleFormEvent(.handShook)
        await next.scripts.waitForScript(containing: "after-register")
        let nextEvents = next.scripts.evaluatedScripts.filter { $0.hasPrefix("dispatchProfileEvent(") }
        XCTAssertEqual(nextEvents.count, 2)
        XCTAssertTrue(nextEvents.first?.contains("before-register") == true)
        XCTAssertTrue(nextEvents.last?.contains("after-register") == true)
    }
}

@MainActor
private final class HeldLifecycleWebViewController: KlaviyoWebViewController {
    let scripts: MockIAFWebViewDelegate

    init(hosting model: IAFWebViewModel) {
        scripts = MockIAFWebViewDelegate(viewModel: model)
        super.init(viewModel: model, webViewFactory: { InertWebView() })
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func evaluateJavaScript(_ script: String) async throws -> Any? {
        try await scripts.evaluateJavaScript(script)
    }
}
