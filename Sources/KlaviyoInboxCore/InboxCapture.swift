//
//  InboxCapture.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 10/8/26.
//

import Foundation
import OSLog
import UserNotifications

package enum InboxCaptureResult: Equatable {
    case captured
    case duplicate
    case skipped
    case failed
    /// The sink did not answer within the capture timeout. The write may still finish in the background.
    case timedOut
}

/// Where a normalized record goes. The shared Inbox store implements this. It must not
/// throw: any failure is reported as `.failed` so capture can never block the notification.
package protocol InboxCaptureSink {
    func capture(_ push: ParsedPush) async -> InboxCaptureResult
}

/// The sink until a store provides one: captures nothing.
package struct NoOpInboxCaptureSink: InboxCaptureSink {
    package init() {}

    package func capture(_ push: ParsedPush) async -> InboxCaptureResult {
        .skipped
    }
}

/// Captures a delivered push: gate on notification permission, parse, hand to the sink. Never throws.
///
/// There is no registration step: linking the Inbox modules turns capture on.
package struct InboxCapture {
    /// The sink production capture uses: the shared App Group store, created lazily on the first capture,
    /// filing each push under the company in its own `_k.c`.
    package static var sink: InboxCaptureSink = InboxStoreCaptureSink()

    /// Longest the notification waits for the sink, in seconds, so a slow store cannot use up the
    /// extension's time.
    package static let defaultTimeout: TimeInterval = 1

    private let isAuthorized: () async -> Bool
    private let sink: InboxCaptureSink
    private let now: () -> Date
    private let timeout: TimeInterval

    package init(
        isAuthorized: @escaping () async -> Bool = InboxCapture.notificationsAuthorized,
        sink: InboxCaptureSink = InboxCapture.sink,
        now: @escaping () -> Date = Date.init,
        timeout: TimeInterval = InboxCapture.defaultTimeout
    ) {
        self.isAuthorized = isAuthorized
        self.sink = sink
        self.now = now
        self.timeout = timeout
    }

    package func capture(userInfo: [AnyHashable: Any]) async -> InboxCaptureResult {
        guard let push = await captureCandidate(from: userInfo) else { return .skipped }
        let result = await captureWithinTimeout(push)
        log(result)
        return result
    }

    /// The push to store, or `nil` when it is not eligible. Each skip logs where it is decided.
    private func captureCandidate(from userInfo: [AnyHashable: Any]) async -> ParsedPush? {
        guard InboxPayloadParser.sendsToInbox(userInfo) else {
            logSkip("Push does not set send_to_inbox; not captured to Mobile Inbox.", userInfo)
            return nil
        }
        guard await isAuthorized() else {
            if #available(iOS 14.0, *) {
                Logger.mobileInboxCapture.debug(
                    "Notification permission not granted; push not captured to Mobile Inbox."
                )
            }
            return nil
        }
        guard let push = InboxPayloadParser.parse(userInfo: userInfo, receivedAt: now()) else {
            logSkip("Klaviyo push has no usable _k.tm, _k.c or _k.timestamp; not captured to Mobile Inbox.", userInfo)
            return nil
        }
        return push
    }

    /// Logs a skip only for a Klaviyo push, so a push from any other sender says nothing.
    private func logSkip(_ message: String, _ userInfo: [AnyHashable: Any]) {
        guard InboxPayloadParser.hasKlaviyoMetadata(userInfo), #available(iOS 14.0, *) else { return }
        Logger.mobileInboxCapture.warning("\(message, privacy: .public)")
    }

    private func log(_ result: InboxCaptureResult) {
        guard #available(iOS 14.0, *) else { return }
        switch result {
        case .failed:
            Logger.mobileInboxCapture.error(
                "Mobile Inbox could not store a captured push; the notification is unaffected."
            )
        case .timedOut:
            Logger.mobileInboxCapture.warning(
                "Mobile Inbox store write exceeded \(timeout)s; continuing without waiting."
            )
        case .captured:
            Logger.mobileInboxCapture.debug("Push captured to Mobile Inbox.")
        case .duplicate:
            Logger.mobileInboxCapture.debug(
                "Push already in Mobile Inbox (duplicate transmission); not stored again."
            )
        case .skipped:
            break
        }
    }

    /// Returns whichever finishes first: the sink's answer or the timeout. A timed-out write is not
    /// cancelled, so it can still complete, but nothing waits for it. This is deliberately not a task
    /// group, which would wait for the slow write before returning.
    private func captureWithinTimeout(_ push: ParsedPush) async -> InboxCaptureResult {
        let sink = sink
        let nanoseconds = UInt64(max(timeout, 0) * 1_000_000_000)
        // Both tasks yield into one stream; only the first answer is read, later ones are dropped.
        let answers = AsyncStream<InboxCaptureResult>(bufferingPolicy: .bufferingOldest(1)) { continuation in
            let timer = Task {
                guard await (try? Task.sleep(nanoseconds: nanoseconds)) != nil else { return }
                continuation.yield(.timedOut)
            }
            Task {
                await continuation.yield(sink.capture(push))
                timer.cancel()
            }
        }
        var iterator = answers.makeAsyncIterator()
        return await iterator.next() ?? .timedOut
    }

    /// Whether the user has allowed notifications. The system does not run the extension when they are
    /// off, so this is a safeguard. Capture is skipped when it can't be verified.
    package static func notificationsAuthorized() async -> Bool {
        let status: UNAuthorizationStatus = await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().getNotificationSettings {
                continuation.resume(returning: $0.authorizationStatus)
            }
        }
        switch status {
        case .authorized, .provisional:
            return true
        default:
            if #available(iOS 14.0, *) { return status == .ephemeral }
            return false
        }
    }
}
