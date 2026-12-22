//
//  KlaviyoCarouselImageLoadingTests.swift
//

@testable import KlaviyoContentExtension
import UIKit

#if canImport(Testing)
import Testing

/// Card image loading in ``KlaviyoCarouselViewController``: off the main thread, in card order, and
/// dropped when the cards are replaced.
@Suite
@MainActor
struct KlaviyoCarouselImageLoadingTests {
    private typealias Fixtures = CarouselImageFixtures

    private let files = TemporaryFiles()
    private let recorder = ImageLoadRecorder()

    /// A controller showing three cards whose attachments are real image files, or none for the
    /// positions in `missing`.
    private func controller(missing: Set<Int> = [], stubbed: Bool = true) throws -> KlaviyoCarouselViewController {
        let controller = KlaviyoCarouselViewController()
        controller.usesSwiftUIBody = false // these tests cover the iOS 13 body
        if stubbed {
            controller.loadImage = { [recorder] url, size, scale in recorder.load(url, size, scale) }
        }
        controller.view.frame = CGRect(x: 0, y: 0, width: 300, height: 300)
        try controller.show(cards(missing: missing))
        return controller
    }

    private func cards(missing: Set<Int> = []) throws -> [CarouselCard] {
        var urls: [String: URL] = [:]
        for position in [1, 2, 3] where !missing.contains(position) {
            urls["card-\(position)"] = try Fixtures.solidFile(size: CGSize(width: 800, height: 800), files: files)
        }
        return try #require(CarouselCard.cards(from: CarouselFixtures.userInfo(), attachmentURLs: urls))
    }

    /// Waits for every queued decode, then for the main-thread hops they enqueued.
    private func drainImageLoads(_ controller: KlaviyoCarouselViewController) async {
        controller.imageQueue.sync {}
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    @Test
    func imagesArriveAfterTheFirstFrame() async throws {
        let controller = try controller()

        #expect(controller.cardViews.allSatisfy { $0.image == nil }, "no decode before the first frame")

        await drainImageLoads(controller)
        #expect(controller.cardViews.allSatisfy { $0.image != nil })
    }

    @Test
    func imagesDecodeOffTheMainThreadInCardOrder() async throws {
        let controller = try controller()
        let urls = controller.cardViews.compactMap(\.card.imageURL)

        await drainImageLoads(controller)

        #expect(recorder.calls.map(\.url) == urls)
        #expect(!recorder.calls.contains { $0.onMainThread })
    }

    @Test
    func decodesAtTheCardWidthAndScreenScale() async throws {
        let controller = try controller()
        let scale = controller.traitCollection.displayScale > 0
            ? controller.traitCollection.displayScale
            : UIScreen.main.scale

        await drainImageLoads(controller)

        let call = try #require(recorder.calls.first)
        #expect(call.pixelSize == CarouselImageLoader.pixelSize(forCardWidth: 300, displayScale: scale))
        #expect(call.scale == scale)
    }

    @Test
    func cardWithoutAnAttachmentKeepsItsPlaceholder() async throws {
        let controller = try controller(missing: [2])

        await drainImageLoads(controller)

        #expect(controller.cardViews.map { $0.image != nil } == [true, false, true])
        #expect(recorder.calls.count == 2, "no decode is attempted without an attachment")
    }

    @Test
    func replacedCardsDropTheirPendingImages() async throws {
        let controller = KlaviyoCarouselViewController()
        controller.usesSwiftUIBody = false // these tests cover the iOS 13 body
        controller.loadImage = { [recorder] url, size, scale in recorder.load(url, size, scale) }
        controller.view.frame = CGRect(x: 0, y: 0, width: 300, height: 300)
        // Hold the image queue so the first cards' decodes are still queued when they're replaced.
        let release = DispatchSemaphore(value: 0)
        controller.imageQueue.async { release.wait() }
        let firstCards = try cards()
        let secondCards = try cards()

        controller.show(firstCards)
        let firstViews = controller.cardViews
        controller.show(secondCards)
        release.signal()
        await drainImageLoads(controller)

        #expect(recorder.calls.map(\.url) == secondCards.compactMap(\.imageURL))
        #expect(firstViews.allSatisfy { $0.image == nil })
        #expect(controller.cardViews.allSatisfy { $0.image != nil })
    }

    @Test
    func cardsAreTheSameSizeWhateverTheirImageShape() async throws {
        let controller = try controller()
        let shapes = [CGSize(width: 600, height: 300), CGSize(width: 300, height: 300), CGSize(width: 300, height: 600)]
        for (cardView, shape) in zip(controller.cardViews, shapes) {
            cardView.image = Fixtures.image(size: shape, background: .green)
        }

        controller.view.layoutIfNeeded()

        let frames = controller.cardViews.map(\.imageFrame.size)
        #expect(Set(frames.map { "\($0)" }).count == 1, "\(frames)")
        #expect(frames[0].width == 300)
        #expect(frames[0].height == 300 * CarouselLayout.imageAspectRatio)
    }

    @Test
    func decodedImagesAreCroppedToTheCardRatio() async throws {
        let controller = try controller(stubbed: false)

        await drainImageLoads(controller)

        for cardView in controller.cardViews {
            let size = try #require(cardView.image?.size)
            #expect(abs(size.height / size.width - CarouselLayout.imageAspectRatio) <= 0.01)
        }
    }
}

/// Records image loads from the controller's image queue and returns a small image for each.
private final class ImageLoadRecorder {
    struct Call {
        let url: URL
        let pixelSize: CGSize
        let scale: CGFloat
        let onMainThread: Bool
    }

    private let lock = NSLock()
    private var recorded: [Call] = []

    var calls: [Call] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func load(_ url: URL, _ pixelSize: CGSize, _ scale: CGFloat) -> UIImage? {
        lock.lock()
        recorded.append(Call(url: url, pixelSize: pixelSize, scale: scale, onMainThread: Thread.isMainThread))
        lock.unlock()
        return CarouselImageFixtures.image(size: CGSize(width: 2, height: 1), background: .green)
    }
}
#endif
