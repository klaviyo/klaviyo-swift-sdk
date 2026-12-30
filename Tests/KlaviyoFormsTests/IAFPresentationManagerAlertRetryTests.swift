//
//  IAFPresentationManagerAlertRetryTests.swift
//  klaviyo-swift-sdk
//

@testable import KlaviyoCore
@testable import KlaviyoForms
import UIKit
import WebKit
import XCTest

/// Covers the retry that delays a fullscreen form while a `UIAlertController` is on screen.
@MainActor
final class IAFPresentationManagerAlertRetryTests: XCTestCase {
    /// Short retry delay so each test runs in well under a second.
    private static let retryDelay: TimeInterval = 0.05

    /// Long enough for several retries to run at ``retryDelay``.
    private static let settleTime: TimeInterval = 0.3

    /// Upper bound on top-view-controller lookups during ``settleTime``. A retry that ignores
    /// cancellation loops with no delay and makes thousands of lookups.
    private static let maxLookupsWhileAlertShown = 20

    private var manager: IAFPresentationManager!
    private var isAlertShown = true
    private var topLookups = 0
    private var presentCount = 0
    private let alert = UIAlertController(title: nil, message: nil, preferredStyle: .alert)
    private let hostController = UIViewController()

    override class func setUp() {
        super.setUp()
        registerWithUIKitServicesOnMain()
    }

    override func setUp() async throws {
        try await super.setUp()
        environment = KlaviyoEnvironment.test()
        resetPresentationManagerStores()
        isAlertShown = true
        topLookups = 0
        presentCount = 0
        manager = IAFPresentationManager(
            viewController: InertWebViewController(hosting: StubWebViewModel())
        )
        manager.alertRetryDelay = Self.retryDelay
        manager.topViewControllerProvider = { [unowned self] in
            topLookups += 1
            return isAlertShown ? alert : hostController
        }
        manager.presentModally = { [unowned self] _, _ in presentCount += 1 }
    }

    override func tearDown() async throws {
        manager.destroyWebviewAndListeners()
        manager = nil
        resetPresentationManagerStores()
        try await super.tearDown()
    }

    func testOneRequestDuringAlertPresentsOnceAfterAlertCloses() async throws {
        requestFullscreenForm()
        try await settle()
        XCTAssertEqual(presentCount, 0)

        isAlertShown = false
        await assertEventually { self.presentCount == 1 }
        try await settle()
        XCTAssertEqual(presentCount, 1)
    }

    func testTwoRequestsDuringAlertDoNotLoopAndPresentOnce() async throws {
        requestFullscreenForm()
        requestFullscreenForm()
        try await settle()
        XCTAssertLessThan(topLookups, Self.maxLookupsWhileAlertShown)
        XCTAssertEqual(presentCount, 0)

        isAlertShown = false
        await assertEventually { self.presentCount == 1 }
        try await settle()
        XCTAssertEqual(presentCount, 1)
    }

    func testRequestAfterAlertClosesCancelsPendingRetry() async throws {
        requestFullscreenForm()
        isAlertShown = false
        requestFullscreenForm()
        XCTAssertEqual(presentCount, 1)
        try await settle()
        XCTAssertEqual(presentCount, 1)
    }

    func testDismissDuringAlertCancelsRetry() async throws {
        requestFullscreenForm()
        manager.dismissForm()
        isAlertShown = false
        try await settle()
        XCTAssertEqual(presentCount, 0)
    }

    func testFlexibleRequestDuringAlertCancelsFullscreenRetry() async throws {
        requestFullscreenForm()
        manager.handleFormEvent(.present(withLayout: FormLayout(position: .bottom)))
        isAlertShown = false
        try await settle()
        XCTAssertEqual(presentCount, 0)
    }

    func testAPIKeyChangeDuringAlertCancelsRetry() async throws {
        manager.indexHtmlFileUrl = try XCTUnwrap(
            Bundle.module.url(forResource: "IAFUnitTest", withExtension: "html")
        )
        manager.makeViewController = { InertWebViewController(hosting: $0) }
        manager.fetchInitialAuthToken = { _ in nil }
        SDKConfigStore.shared.update(KlaviyoConfig(apiKey: "new-key"))
        // Long enough for the new webview to exist when a retry that was not cancelled fires.
        manager.alertRetryDelay = 1

        requestFullscreenForm()
        manager.restartFormsSession()
        await assertEventually { self.manager.viewModel?.apiKey == "new-key" }
        isAlertShown = false
        try await settle(for: 1.5)
        XCTAssertNotNil(manager.viewController)
        XCTAssertEqual(presentCount, 0)
    }

    // MARK: - Helpers

    private func requestFullscreenForm() {
        manager.handleFormEvent(.present(withLayout: FormLayout(position: .fullscreen)))
    }

    private func settle(for duration: TimeInterval = settleTime) async throws {
        try await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
    }
}

/// Minimal view model for an ``InertWebViewController`` that never loads a page.
private final class StubWebViewModel: KlaviyoWebViewModeling {
    let url = URL(fileURLWithPath: "/dev/null")
    weak var delegate: KlaviyoWebViewDelegate?
    let loadScripts: Set<WKUserScript>? = nil
    let messageHandlers: Set<String>? = nil

    func handleNavigationEvent(_ event: WKNavigationEvent) {}
    func handleScriptMessage(_ message: WKScriptMessage) {}
}
