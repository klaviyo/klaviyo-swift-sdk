//
//  CarouselImageLoadToken.swift
//

import Foundation

/// Cancels one ``KlaviyoCarouselViewController`` image load, so images decoded for cards that have
/// since been replaced are dropped. Checked from the image queue and the main thread.
final class CarouselImageLoadToken {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        defer { lock.unlock() }
        cancelled = true
    }
}
