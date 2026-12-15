//
//  KlaviyoSDK+Forms.swift
//  klaviyo-swift-sdk
//
//  Created by Andrew Balmer on 2/20/25.
//

import Foundation
import KlaviyoCore
import OSLog

/// Controls whether in-app form WebView console messages are relayed to the native logger.
///
/// This is disabled by default. Hosts can enable it for diagnostic builds without relying on
/// process environment variables, which are unavailable to TestFlight users.
final class WebConsoleLoggingConfig: @unchecked Sendable {
    static let shared = WebConsoleLoggingConfig()

    private let lock = NSLock()
    private var _isEnabled = false

    var isEnabled: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _isEnabled
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _isEnabled = newValue
        }
    }
}

extension KlaviyoSDKModule {
    /// Enables or disables relaying JavaScript console output from in-app forms to the native logger.
    ///
    /// Disabled by default. This setting applies when the next in-app form WebView is created.
    /// - Parameter enabled: Whether to relay WebView console output.
    /// - Returns: The current SDK instance, for chaining.
    @_spi(KlaviyoPrivate)
    @discardableResult
    public func setWebConsoleLoggingEnabled(_ enabled: Bool) -> Self {
        WebConsoleLoggingConfig.shared.isEnabled = enabled
        return self
    }

    /// Registers app to receive and display In-App Forms from Klaviyo.
    ///
    /// This will load forms data and establish ongoing listeners to present a form to the user
    /// whenever a form is triggered by an event or condition according to the targeting and behavior
    /// settings configured for forms in your Klaviyo account.
    ///
    /// - Parameter configuration: Configuration options for In-App Forms, including session timeout duration.
    ///   Defaults to a 1-hour session timeout.
    ///
    /// - Note: a public API key is required, so ``KlaviyoSDK().initialize(with:)`` must be called first. If the API key changes, the session will be re-initialized automatically with the new key.
    @MainActor
    @discardableResult
    public func registerForInAppForms(configuration: InAppFormsConfig = InAppFormsConfig()) -> Self {
        IAFPresentationManager.shared.initializeIAF(configuration: configuration)
        return self
    }

    /// Requests a form by ID, overriding automatic targeting and timing rules.
    ///
    /// Register for In-App Forms first. Calls without an active Forms runtime, including during
    /// the initial authentication wait or after a load failure, are dropped. While forms data loads,
    /// only the latest request is retained for less than the active configuration's
    /// ``InAppFormsConfig/eventReplayWindow``. Zero disables waiting; ready requests still dispatch.
    /// Blank IDs are ignored. Nonblank IDs are passed unchanged, including surrounding whitespace.
    ///
    /// Every ready request is forwarded, including repeated IDs and requests while a form is visible.
    /// The form must be available to the active company.
    /// Onsite controls presentation; this method does not guarantee that a form will display.
    /// - Parameter formId: The ID of the form to request.
    /// - Returns: The current SDK instance, for chaining.
    @MainActor
    @discardableResult
    public func openForm(_ formId: String) -> Self {
        IAFPresentationManager.shared.openForm(formId)
        return self
    }

    /// Starts a draft in-app forms preview session with a preview token from the Klaviyo form
    /// editor.
    ///
    /// Starting a preview is like unregistering and registering again: if forms are registered,
    /// the current session is torn down, dismissing any form on screen, and a new session starts
    /// that loads draft forms for `token`. If ``registerForInAppForms(configuration:)`` hasn't
    /// been called yet, the token is held and the preview starts when forms register; no forms are
    /// shown before then.
    ///
    /// A preview token is a short-lived credential for on-device testing of draft forms. The token
    /// is held in memory only and is never persisted or logged. A malformed token is ignored with a
    /// warning and changes nothing. When the preview expires, the token is cleared and published
    /// forms return in the next session, such as after the next app launch.
    /// ``unregisterFromInAppForms()`` also clears it.
    ///
    /// - Parameter token: The preview token.
    /// - Returns: The current SDK instance, for chaining.
    @MainActor
    @discardableResult
    public func startFormsPreview(_ token: String) -> Self {
        FormsPreviewTokenStore.shared.startPreview(token)
        return self
    }

    /// Ends the draft in-app forms preview session started by ``startFormsPreview(_:)``. If forms
    /// are registered, the current session is torn down, dismissing any form on screen, and a new
    /// session starts that loads published forms.
    ///
    /// - Returns: The current SDK instance, for chaining.
    @MainActor
    @discardableResult
    public func endFormsPreview() -> Self {
        FormsPreviewTokenStore.shared.endPreview()
        return self
    }

    /// Starts a forms preview from a deep link, such as the link or QR code from the Klaviyo form
    /// editor's **Preview on device** button.
    ///
    /// If `url` has a `klaviyo-forms-preview` query parameter holding a well-formed preview token,
    /// a preview starts as if the token were passed to ``startFormsPreview(_:)`` and this returns
    /// `true`.
    /// Otherwise this returns `false` and changes nothing, so call it first from your deep link
    /// handling and fall through when it returns `false`. Any scheme, host and path are accepted.
    /// A malformed token logs a warning without the token and returns `false`.
    ///
    /// May be called before or after ``registerForInAppForms(configuration:)``; before, the
    /// preview starts when forms register.
    ///
    /// - Parameter url: The deep link that opened the app.
    /// - Returns: `true` if the link started a forms preview.
    @MainActor
    @discardableResult
    public func handleFormsPreviewLink(_ url: URL) -> Bool {
        guard let parameter = FormsPreview.previewTokenParameter(in: url) else { return false }
        guard FormsPreviewTokenStore.validate(parameter) == parameter else {
            if #available(iOS 14.0, *) {
                Logger.webViewLogger.warning("Ignoring forms preview link with a malformed token")
            }
            return false
        }
        return FormsPreviewTokenStore.shared.startPreview(parameter)
    }

    /// Unregisters app from receiving In-App Forms and cleans up resources associated with In-App Forms (e.g. web view resources, subscriptions, state)
    @MainActor
    @discardableResult
    public func unregisterFromInAppForms() -> Self {
        // Registering again loads published forms
        FormsPreviewTokenStore.shared.clear()
        IAFPresentationManager.shared.destroyWebviewAndListeners()

        return self
    }

    /// Registers a handler to be called when form lifecycle events occur.
    ///
    /// The handler will be invoked when:
    /// - A form is shown (``FormLifecycleEvent/formShown(formId:formName:)``)
    /// - A form is dismissed (``FormLifecycleEvent/formDismissed(formId:formName:)``)
    /// - A user taps a CTA in a form, whether it opens an in-app deep link or an external/system
    ///   URL (``FormLifecycleEvent/formCtaClicked(formId:formName:buttonLabel:deepLinkUrl:)``)
    ///
    /// Each event case carries contextual data including `formId`, `formName`, and
    /// CTA-specific fields (`buttonLabel`, `deepLinkUrl`) where applicable.
    ///
    /// The handler is called on the main thread.
    ///
    /// Example usage:
    /// ```swift
    /// KlaviyoSDK().registerFormLifecycleHandler { event in
    ///     switch event {
    ///     case .formShown(let formId, let formName):
    ///         Analytics.track("Form Shown", properties: ["formId": formId])
    ///     case .formDismissed(let formId, let formName):
    ///         Analytics.track("Form Dismissed", properties: ["formId": formId])
    ///     case .formCtaClicked(let formId, let formName, let buttonLabel, let deepLinkUrl):
    ///         Analytics.track("Form CTA Clicked", properties: [
    ///             "formId": formId,
    ///             "buttonLabel": buttonLabel,
    ///             "url": deepLinkUrl.absoluteString
    ///         ])
    ///     }
    /// }
    /// ```
    ///
    /// - Parameter handler: A closure receiving the ``FormLifecycleEvent`` with all contextual data.
    /// - Returns: A KlaviyoSDK instance for chaining.
    @MainActor
    @discardableResult
    public func registerFormLifecycleHandler(_ handler: @escaping (FormLifecycleEvent) -> Void) -> Self {
        IAFPresentationManager.shared.registerFormLifecycleHandler(handler)
        return self
    }

    /// Unregisters any form lifecycle handler that was previously registered.
    ///
    /// - Returns: A KlaviyoSDK instance for chaining.
    @MainActor
    @discardableResult
    public func unregisterFormLifecycleHandler() -> Self {
        IAFPresentationManager.shared.unregisterFormLifecycleHandler()
        return self
    }

    /// Registers a synchronous handler that returns whether a form may display.
    /// Returning `false` rejects the request. A later registration replaces the handler.
    @MainActor
    @discardableResult
    public func registerFormWillDisplayHandler(_ handler: @escaping (FormWillDisplay) -> Bool) -> Self {
        IAFPresentationManager.shared.registerFormWillDisplayHandler(handler)
        return self
    }

    /// Removes the display handler. Subsequent display requests are allowed.
    @MainActor
    @discardableResult
    public func unregisterFormWillDisplayHandler() -> Self {
        IAFPresentationManager.shared.unregisterFormWillDisplayHandler()
        return self
    }

    /// Registers a bridge handler that resolves each display request asynchronously.
    @MainActor
    @_spi(KlaviyoPrivate)
    public func registerFormDisplayBridgeHandler(_ handler: @escaping (FormWillDisplay, FormDisplayReply) -> Void) {
        IAFPresentationManager.shared.registerFormDisplayBridgeHandler(handler)
    }

    /// Streams whether the app is registered for In-App Forms: the current state first, then
    /// every change, including when the SDK unregisters itself after a failed KlaviyoJS handshake.
    /// Each call returns an independent stream; cancel its iteration to stop observing.
    ///
    /// Registration changes asynchronously, so a change arrives after
    /// ``registerForInAppForms(configuration:)`` or ``unregisterFromInAppForms()`` returns.
    ///
    /// This method is for internal use only and should not be used in production applications.
    ///
    /// - Returns: A stream that yields `true` while registered.
    @MainActor
    @_spi(KlaviyoPrivate)
    public func formsRegistrationStates() -> AsyncStream<Bool> {
        IAFPresentationManager.shared.registrationStates()
    }

    /// Registers app to receive and display In-App Forms from Klaviyo with a custom asset source.
    ///
    /// This method is for internal use only and should not be used in production applications.
    /// It provides the same functionality as ``registerForInAppForms(configuration:)`` but allows
    /// specifying a custom asset source for testing purposes.
    ///
    /// - Parameters:
    ///   - configuration: Configuration options for In-App Forms, including session timeout duration.
    ///     Defaults to a 1-hour session timeout.
    ///   - assetSource: A custom source URL for the form assets.
    @MainActor
    @_spi(KlaviyoPrivate)
    @available(*, deprecated, message: "This function is for internal use only, and should not be used in production applications")
    public func registerForInAppForms(configuration: InAppFormsConfig = InAppFormsConfig(), assetSource: String) {
        IAFPresentationManager.shared.initializeIAF(configuration: configuration, assetSource: assetSource)
    }
}
