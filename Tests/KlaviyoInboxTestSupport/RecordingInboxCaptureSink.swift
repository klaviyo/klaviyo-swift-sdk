//
//  RecordingInboxCaptureSink.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 10/8/26.
//

import Foundation
import KlaviyoInboxCore

/// Records every push it is handed and answers with a fixed result. Safe to read from any thread.
package final class RecordingInboxCaptureSink: InboxCaptureSink {
    private let lock = NSLock()
    private var storage: [ParsedPush] = []
    private var storedResult: InboxCaptureResult

    package init(result: InboxCaptureResult = .captured) {
        storedResult = result
    }

    package var pushes: [ParsedPush] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    package func capture(_ push: ParsedPush) async -> InboxCaptureResult {
        lock.lock()
        defer { lock.unlock() }
        storage.append(push)
        return storedResult
    }
}
