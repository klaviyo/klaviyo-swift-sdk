//
//  Klaviyo.swift
//
//  Created by Katherine Keuper on 9/14/15.
//  Copyright (c) 2022 Klaviyo. All rights reserved.
//

import AnyCodable
import Foundation
#if SWIFT_PACKAGE
import KlaviyoAutomaticPushBootstrap
#endif
import KlaviyoCore
import OSLog
import UIKit

/// Funnels SDK entry-point work onto the main queue, ensuring all orchestration work is serialised
/// on the main queue (FIFO) so call ordering is deterministic.
func dispatchOnMainThread(_ work: @escaping () -> Void) {
    DispatchQueue.main.async {
        work()
    }
}

/// Orders automatic APNs callbacks across the short-lived `KlaviyoSDK` values created by the
/// app-delegate hook. Notification-settings reads are asynchronous and may finish out of order;
/// only the generation belonging to the newest callback is allowed to dispatch its token.
final class AutomaticPushTokenSequence: @unchecked Sendable {
    private let lock = NSLock()
    private var latestGeneration: UInt64 = 0

    func claimGeneration() -> UInt64 {
        lock.lock(); defer { lock.unlock() }
        latestGeneration &+= 1
        return latestGeneration
    }

    func performIfLatest(_ generation: UInt64, operation: () -> Void) {
        lock.lock(); defer { lock.unlock() }
        guard generation == latestGeneration else { return }
        operation()
    }
}

/// The main interface for the Klaviyo SDK.
/// Create a new instance as follows:
///
/// ```swift
/// let sdk = KlaviyoSDK()
/// sdk.initialize(apiKey: "myapikey")
/// ```
///
/// From there you can you can call the additional methods below to track events and profile.
public struct KlaviyoSDK {
    private static let registerEventDispatcher: Void = EventDispatcher.shared.register(KlaviyoEventDispatcher())
    private static let automaticPushTokenSequence = AutomaticPushTokenSequence()

    /// Default initializer for the Klaviyo SDK.
    public init() {
        _ = Self.registerEventDispatcher
    }

    /// Returns the email for the current user, if any.
    public var email: String? {
        IdentityStore.shared.current.email
    }

    /// Returns the phoneNumber for the current user, if any.
    public var phoneNumber: String? {
        IdentityStore.shared.current.phoneNumber
    }

    /// Returns the external id for the current user, if any.
    public var externalId: String? {
        IdentityStore.shared.current.externalId
    }

    /// Returns the push token for the current user, if any.
    public var pushToken: String? {
        IdentityStore.shared.pushToken?.pushToken
    }

    /// Whether logging is currently enabled for the Klaviyo SDK.
    ///
    /// Logging is enabled by default. When disabled, all `os.Logger` output,
    /// legacy `LoggerClient` error logging, and runtime warnings are silenced.
    public var isLoggingEnabled: Bool {
        KlaviyoLogConfig.shared.isLoggingEnabled
    }

    /// Enable or disable logging for the Klaviyo SDK.
    ///
    /// When disabled, all log output across KlaviyoCore, KlaviyoSwift,
    /// KlaviyoForms, and KlaviyoLocation is silenced. Re-enabling restores
    /// logging immediately.
    ///
    /// - Note: This setting does not affect `KlaviyoSwiftExtension`, which runs
    ///   in a separate app-extension process where this in-memory toggle does
    ///   not apply.
    /// - Parameter enabled: Pass `true` to enable logging, `false` to disable.
    /// - Returns: The current `KlaviyoSDK` instance, for chaining.
    @discardableResult
    public func setLoggingEnabled(_ enabled: Bool) -> KlaviyoSDK {
        KlaviyoLogConfig.shared.isLoggingEnabled = enabled
        return self
    }

    /// Initialize the swift SDK with the given api key.
    /// NOTE: if the SDK has been initialized previously this will result in the profile
    /// information being reset and the token data being reassigned (see ``resetProfile()`` for details.)
    /// - Parameter apiKey: your public api key from the Klaviyo console
    /// - Returns: a KlaviyoSDK instance
    @discardableResult
    public func initialize(with apiKey: String) -> KlaviyoSDK {
        KlaviyoAutomaticPushBootstrapLinkerAnchor()
        dispatchOnMainThread { KlaviyoCommands.initialize(apiKey) }
        klaviyoSwiftEnvironment.injectNotificationDelegate()
        return self
    }

    /// Set a profile in your Klaviyo account.
    /// Future SDK calls will use this data when making api requests to Klaviyo.
    /// NOTE: this will move any set push tokens over to this profile.
    /// NOTE: this will trigger a reset of existing profile see ``resetProfile()`` for details.
    /// - Parameter profile: a profile object to send to Klaviyo
    public func set(profile: Profile) {
        dispatchOnMainThread { KlaviyoCommands.enqueueProfile(profile) }
    }

    /// Clears all stored profile identifiers (e.g. email or phone) and starts a new tracked profile.
    /// NOTE: if a push token was registered to the current profile, Klaviyo will disassociate it
    /// from the current profile. Existing token data will be associated with a new anonymous profile.
    /// This should be called whenever an active user in your app is removed (e.g. after a logout).
    public func resetProfile() {
        dispatchOnMainThread { KlaviyoCommands.resetProfile() }
    }

    /// Sets the badge number on the application icon. Syncs with the persisted count
    /// stored in the User Defaults suite set up with the App Group. Used to set the badge count
    /// to 0 when autoclearing is turned on (in the plist). Can be called otherwise as well.
    public func setBadgeCount(_ count: Int) {
        // No initialization gate: setting the badge is a purely local operation
        // (OS badge + app-group UserDefaults) with no dependency on the SDK's API
        // key, profile, or store state. Gating on initialization only created an
        // ordering race with the async `initialize(with:)`, so we apply the badge
        // unconditionally. When no app group is configured this is a no-op.
        Task {
            await BadgeManager.setBadgeCount(count)
        }
    }

    /// Set the current user's email.
    /// - Parameter email: a string containing the user's email.
    /// - Returns: a KlaviyoSDK instance
    @discardableResult
    public func set(email: String) -> KlaviyoSDK {
        dispatchOnMainThread { KlaviyoCommands.setEmail(email) }
        return self
    }

    /// Set the current user's phone number.
    /// NOTE: The phone number should be in a format that Klaviyo accepts.
    /// See https://help.klaviyo.com/hc/en-us/articles/360046055671-Accepted-phone-number-formats-for-SMS-in-Klaviyo
    /// for information on phone numbers Klaviyo accepts.
    /// - Parameter phoneNumber: a string containing the user's phone number.
    /// - Returns: a KlaviyoSDK instance
    @discardableResult
    public func set(phoneNumber: String) -> KlaviyoSDK {
        dispatchOnMainThread { KlaviyoCommands.setPhoneNumber(phoneNumber) }
        return self
    }

    /// Set the current user's external id.
    /// This could be an id from a system external to Klaviyo, for example your backend's user id.
    /// NOTE: Please consult with https://help.klaviyo.com/hc/en-us/articles/12902308138011-Understanding-identity-resolution-in-Klaviyo-
    /// and familiarize yourself with identity resolution before using this identifier.
    /// - Parameter externalId: a string containing an external id
    /// - Returns: a KlaviyoSDK instance
    @discardableResult
    public func set(externalId: String) -> KlaviyoSDK {
        dispatchOnMainThread { KlaviyoCommands.setExternalId(externalId) }
        return self
    }

    /// Set a profile property on the current user's propfile.
    /// - Parameter profileAttribute: a profile attribute key to be set on the user's profile.
    /// - Parameter value: any encodable value profile property value.
    /// - Returns: a KlaviyoSDK instance
    @discardableResult
    public func set(profileAttribute: Profile.ProfileKey, value: Any) -> KlaviyoSDK {
        // This seems tricky to implement with Any - might need to restrict to something equatable, encodable....
        dispatchOnMainThread {
            KlaviyoCommands.setProfileProperty(profileAttribute, AnyEncodable(value))
        }
        return self
    }

    /// Create and send an event for the current user.
    /// - Parameter event: the event to be tracked in Klaviyo
    public func create(event: Event) {
        dispatchOnMainThread { KlaviyoCommands.enqueueEvent(event) }
    }

    /// Creates a subscription and consent record for the email, SMS, and/or WhatsApp channels.
    ///
    /// This method subscribes the currently tracked profile to the specified Klaviyo list.
    /// The profile must have at least an email address or phone number set (email keys the email
    /// channel; phone number keys the SMS and WhatsApp channels).
    ///
    /// Use ``Subscription/allAvailableMarketing(listId:customSource:)`` to grant MARKETING consent on
    /// the channels the profile has identifiers for (email and SMS), or the
    /// ``Subscription/init(listId:channels:customSource:)`` initializer with a ``Subscription/Channels``
    /// value to name specific channels and sub-types.
    ///
    /// - Parameter subscription: A ``Subscription`` with the list ID, the channels to request consent
    ///   for, and an optional `customSource` label.
    public func create(subscription: Subscription) {
        dispatchOnMainThread { KlaviyoCommands.enqueueSubscription(subscription) }
    }

    /// Set the current user's push token. This will be associated with profile and can be used to send them push notifications.
    /// - Parameter pushToken: data object containing a push token.
    public func set(pushToken: Data) {
        let apnDeviceToken = pushToken.map { String(format: "%02.2hhx", $0) }.joined()
        set(pushToken: apnDeviceToken)
    }

    /// Set the current user's push token. This will be associated with profile and can be used to send them push notifications.
    /// - Parameter pushToken: String formatted push token.
    public func set(pushToken: String) {
        Task {
            let enablement = await environment.getNotificationSettings()
            dispatchOnMainThread { KlaviyoCommands.setPushToken(pushToken, enablement) }
        }
    }

    /// Automatic APNs callback path. Kept internal so the public/manual API retains its
    /// initialization contract while startup callbacks can buffer the latest token.
    func setAutomatic(pushToken: Data) {
        let apnDeviceToken = pushToken.map { String(format: "%02.2hhx", $0) }.joined()
        let generation = Self.automaticPushTokenSequence.claimGeneration()
        Task {
            let enablement = await environment.getNotificationSettings()
            DispatchQueue.main.async {
                Self.automaticPushTokenSequence.performIfLatest(generation) {
                    KlaviyoCommands.setPushToken(apnDeviceToken, enablement)
                }
            }
        }
    }

    /// Handles a Klaviyo universal tracking link URL by resolving it to a destination URL asynchronously and invoking the registered Deep Link Handler or invoking the AppDelegate or SceneDelegate's link handling logic.
    ///
    /// - Parameter url: the Klaviyo universal tracking link URL.
    /// - Returns: `true` if the URL is a valid Klaviyo universal tracking link; `false` otherwise.
    public func handleUniversalTrackingLink(_ url: URL) -> Bool {
        if !url.isUniversalTrackingUrl {
            if #available(iOS 14.0, *) {
                Logger.navigation.log("URL '\(url)' is not a Klaviyo universal tracking URL and will not be handled by the Klaviyo SDK")
            }
            return false
        }

        dispatchOnMainThread { KlaviyoCommands.trackingLinkReceived(url) }
        return true
    }

    /// Register a custom deep link handler to be used by the SDK when opening Klaviyo deep links.
    ///
    /// If set, this handler will be invoked instead of the default URL opener.
    /// - Parameter handler: a closure receiving the deep link `URL` to handle.
    /// - Returns: a KlaviyoSDK instance for chaining.
    @discardableResult
    public func registerDeepLinkHandler(_ handler: @escaping (URL) -> Void) -> KlaviyoSDK {
        environment.linkHandler.registerCustomHandler(handler)
        return self
    }

    /// Unregisters any custom deep link handler that was previously registered, reverting the SDK to using a fallback deep link handler implementation.
    ///
    /// - Note: For stability and future-proofing, we recommend always having a deep link handler registered
    @discardableResult
    public func unregisterDeepLinkHandler() -> KlaviyoSDK {
        environment.linkHandler.unregisterCustomHandler()
        return self
    }

    /// Returns true if a custom deep link handler is currently registered.
    public var isDeepLinkHandlerRegistered: Bool {
        environment.linkHandler.hasCustomHandler
    }

    /// Track a notificationResponse open event in Klaviyo. NOTE: all callbacks will be made on the main thread.
    /// - Parameters:
    ///   - remoteNotification: the remote notification that was opened
    ///   - completionHandler: a completion handler that will be called with a result for Klaviyo notifications
    /// - Returns: true if the notification originated from Klaviyo, false otherwise.
    public func handle(notificationResponse: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) -> Bool {
        guard notificationResponse.isKlaviyoNotification,
              let preview = formsPreview(from: notificationResponse) else {
            Task { @MainActor in BadgeManager.syncBadgeCount() }
            return false
        }

        if shortCircuitIfAutoTracked(notificationResponse, completionHandler: completionHandler) {
            return true
        }

        defer {
            let categoryIdentifier = notificationResponse.notification.request.content.categoryIdentifier
            klaviyoSwiftEnvironment.pruneCategory(categoryIdentifier)
        }

        // Prune the category if the push with action buttons was dismissed from the Notification Center
        guard notificationResponse.actionIdentifier != UNNotificationDismissActionIdentifier else {
            Task { @MainActor in completionHandler() }
            return true
        }

        startFormsPreview(token: preview.token)
        let properties = preview.properties

        // Detect if this is an action button tap
        if notificationResponse.isActionButtonTap {
            handleActionButtonTap(notificationResponse: notificationResponse, properties: properties)
        } else if let cardTap = consumeCarouselCardTap(notificationResponse) {
            create(event: Event(name: ._openedPush, properties: properties, priority: .high))
            openCarouselCardLink(cardTap, deepLinkHandler: nil)
        } else {
            // Regular notification body tap
            create(event: Event(name: ._openedPush, properties: properties, priority: .high))
            resolveOpenAction(for: notificationResponse, properties: properties, deepLinkHandler: nil)
        }

        Task { @MainActor in
            completionHandler()
        }
        return true
    }

    /// Automatic proxy path that performs the same analytics and open action without taking
    /// ownership of the system completion handler forwarded to the host delegate.
    func handleAutomatically(notificationResponse: UNNotificationResponse) -> Bool {
        handle(notificationResponse: notificationResponse, withCompletionHandler: {})
    }

    /// Track a notificationResponse open event in Klaviyo. NOTE: all callbacks will be made on the main thread.
    /// - Parameters:
    ///   - remoteNotification: the remote notification that was opened
    ///   - completionHandler: a completion handler that will be called with a result for Klaviyo notifications
    ///   - deepLinkHandler: a completion handler that will be called when a notification contains a deep link.
    ///     The handler is invoked only for deep links; external web URLs always route through the
    ///     SDK's external URL opener and bypass this closure.
    /// - Returns: true if the notification originated from Klaviyo, false otherwise.
    @available(*, deprecated, message: "This will be removed in v6.0; use `handle(notificationResponse:withCompletionHandler:)` instead")
    public func handle(notificationResponse: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void, deepLinkHandler: ((URL) -> Void)? = nil) -> Bool {
        guard notificationResponse.isKlaviyoNotification,
              let preview = formsPreview(from: notificationResponse) else {
            Task { @MainActor in BadgeManager.syncBadgeCount() }
            return false
        }

        if shortCircuitIfAutoTracked(notificationResponse, completionHandler: completionHandler) {
            return true
        }

        defer {
            let categoryIdentifier = notificationResponse.notification.request.content.categoryIdentifier
            klaviyoSwiftEnvironment.pruneCategory(categoryIdentifier)
        }

        // Prune the category if the push with action buttons was dismissed from the Notification Center
        guard notificationResponse.actionIdentifier != UNNotificationDismissActionIdentifier else {
            Task { @MainActor in completionHandler() }
            return true
        }

        startFormsPreview(token: preview.token)
        let properties = preview.properties

        if notificationResponse.isActionButtonTap {
            handleActionButtonTap(notificationResponse: notificationResponse, properties: properties)
        } else if let cardTap = consumeCarouselCardTap(notificationResponse) {
            create(event: Event(name: ._openedPush, properties: properties, priority: .high))
            openCarouselCardLink(cardTap, deepLinkHandler: deepLinkHandler)
        } else {
            create(event: Event(name: ._openedPush, properties: properties, priority: .high))
            resolveOpenAction(for: notificationResponse, properties: properties, deepLinkHandler: deepLinkHandler)
        }
        Task { @MainActor in
            completionHandler()
        }
        return true
    }

    /// The notification's forms preview token and its properties with the token removed, or `nil`
    /// when the properties can't be read. Has no side effects; see ``startFormsPreview(token:)``.
    private func formsPreview(
        from notificationResponse: UNNotificationResponse
    ) -> (token: String?, properties: [String: Any])? {
        guard let properties = notificationResponse.klaviyoProperties else { return nil }
        return notificationResponse.klaviyoFormsPreview(in: properties)
    }

    /// Starts a forms preview session with `token` through the shared ``FormsPreviewTokenStore``,
    /// restarting registered forms; without KlaviyoForms the token is held and has no effect.
    /// A `nil` token does nothing, and a malformed one logs a warning that omits it. Called only
    /// for a real open, after the dismiss and auto-track checks.
    private func startFormsPreview(token: String?) {
        guard let token else { return }
        if let validated = FormsPreviewTokenStore.validate(token), validated == token {
            Task { @MainActor in FormsPreviewTokenStore.shared.startPreview(validated) }
        } else if #available(iOS 14.0, *) {
            Logger.notifications.warning("Ignoring opened push with a malformed forms preview token")
        }
    }

    /// Returns `true` and fires the completion handler when the Klaviyo proxy delegate has
    /// already auto-tracked this response. The proxy calls `handle(...)` and marks the
    /// request ID before forwarding to any host delegate — a subsequent host call for the
    /// same response would emit a duplicate `Opened Push`.
    private func shortCircuitIfAutoTracked(
        _ notificationResponse: UNNotificationResponse,
        completionHandler: @escaping () -> Void
    ) -> Bool {
        let dedupKey = notificationResponse.klaviyoDedupKey
        guard KlaviyoNotificationDelegate.shared.wasAutoTracked(dedupKey: dedupKey) else {
            return false
        }
        Task { @MainActor in completionHandler() }
        return true
    }

    /// Resolves the open action for a body tap: deep link, web URL, or neither.
    ///
    /// Deep link wins when both are present. The composer enforces a single action
    /// type at creation, so this only matters for direct-API or test-tooling sends.
    ///
    /// When `deepLinkHandler` is non-nil, the deep link is delivered to that closure
    /// instead of being routed through `DeepLinkManager`. External web URLs always
    /// route through `DeepLinkManager.openExternalURL` and intentionally bypass the closure.
    private func resolveOpenAction(
        for notificationResponse: UNNotificationResponse,
        properties: [String: Any],
        deepLinkHandler: ((URL) -> Void)?
    ) {
        if let deepLinkURL = notificationResponse.klaviyoDeepLinkURL(in: properties) {
            if notificationResponse.klaviyoWebUrl(in: properties) != nil, #available(iOS 14.0, *) {
                Logger.notifications.warning(
                    "Both url and web_url are present; url (deep link) takes precedence and web_url is ignored."
                )
            }
            if let deepLinkHandler = deepLinkHandler {
                Task { @MainActor in
                    deepLinkHandler(deepLinkURL)
                }
            } else {
                Task { @MainActor in await DeepLinkManager.openDeepLink(deepLinkURL) }
            }
        } else if let webUrl = notificationResponse.klaviyoWebUrl(in: properties) {
            Task { @MainActor in await DeepLinkManager.openExternalURL(webUrl) }
        }
    }

    /// Handles action button tap events.
    ///
    /// This method:
    /// - Tracks a `$opened_push` event with button properties (Button Label, Button Action, Button Link)
    /// - Handles action-specific deep links or `open_url` external URLs (or falls back to default
    ///   notification URL)
    ///
    /// - Parameters:
    ///   - notificationResponse: The notification response containing action info
    ///   - properties: The Klaviyo notification properties
    private func handleActionButtonTap(
        notificationResponse: UNNotificationResponse,
        properties: [String: Any]
    ) {
        // Create event properties with action metadata
        var actionProperties = properties
        if let label = notificationResponse.actionButtonLabel {
            actionProperties["Button Label"] = label
        }

        if let buttonId = notificationResponse.actionButtonId {
            actionProperties["Button ID"] = buttonId
        }

        if let actionType = notificationResponse.actionButtonType {
            actionProperties["Button Action"] = actionType.displayName()
        }

        if let url = notificationResponse.actionButtonURL(in: properties) {
            switch notificationResponse.actionButtonType {
            case .deepLink:
                actionProperties["Button Link"] = url.absoluteString
                Task { @MainActor in await DeepLinkManager.openDeepLink(url) }
            case .openUrl:
                actionProperties["Button Link"] = url.absoluteString
                guard url.hasAllowedOpenUrlScheme else {
                    if #available(iOS 14.0, *) {
                        Logger.notifications.warning(
                            "Action button open_url scheme not in the allowed list; ignoring."
                        )
                    }
                    break
                }
                Task { @MainActor in await DeepLinkManager.openExternalURL(url) }
            case .openApp, .none:
                break
            }
        }

        // Track action button event
        create(event: Event(name: ._openedPush, properties: actionProperties, priority: .high))
    }
}

extension KlaviyoSDK: KlaviyoSDKModule {}

// MARK: - Private Helpers

extension URL {
    /// Determines whether the provided URL is a Klaviyo universal tracking URL.
    fileprivate var isUniversalTrackingUrl: Bool {
        ["http", "https"].contains(scheme?.lowercased()) && path.hasPrefix("/u/")
    }
}
