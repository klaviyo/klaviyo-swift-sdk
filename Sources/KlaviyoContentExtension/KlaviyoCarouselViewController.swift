//
//  KlaviyoCarouselViewController.swift
//

import KlaviyoSwiftExtension
import OSLog
import UIKit
import UserNotifications
import UserNotificationsUI

/// Renders a Klaviyo carousel push as swipeable cards with page dots.
///
/// Add a Notification Content Extension target to your app and make its principal class a
/// subclass of this one:
///
/// ```swift
/// import KlaviyoContentExtension
///
/// class NotificationViewController: KlaviyoCarouselViewController {}
/// ```
///
/// In the extension's Info.plist, set `UNNotificationExtensionCategory` to `com.klaviyo.carousel`,
/// `UNNotificationExtensionUserInteractionEnabled` to `YES`, and `klaviyo_app_group` to the App Group
/// your app and Notification Service Extension share. The extension needs that App Group too.
///
/// The system shows the notification's title and body above the cards. The notification's buttons
/// appear below them.
open class KlaviyoCarouselViewController: UIViewController, UNNotificationContentExtension {
    static let appGroupInfoDictionaryKey = "klaviyo_app_group"

    // On iOS 14+ the body is a SwiftUI `TabView` hosted as a child controller. iOS 13 has no paged
    // `TabView`, so it keeps a UIKit scroll view and page control. When the SDK drops iOS 13, delete the
    // members marked "iOS 13", ``CarouselCardView``, the `usesSwiftUIBody` branches, the
    // `#available(iOS 14.0, *)` checks and `CarouselLayout.page(forOffset:pageWidth:)`; nothing else
    // needs to change.

    /// What the SwiftUI body renders. Read by tests.
    let bodyModel = CarouselBodyModel()
    private var layout = CarouselLayout(cards: [], fullTextHeight: 0)
    private var requestIdentifier = ""
    private var imageLoad = CarouselImageLoadToken()

    // iOS 13 body
    private let scrollView = UIScrollView()
    private let pageStack = UIStackView()
    private let pageControl = UIPageControl()
    private(set) var cardViews: [CarouselCardView] = []

    /// Whether the body is the hosted SwiftUI tree. Overridable (before the view loads) so tests can
    /// run the iOS 13 body on a newer OS.
    var usesSwiftUIBody: Bool = {
        if #available(iOS 14.0, *) { return true }
        return false
    }()

    /// The serial queue card images decode on, one at a time in card order, so the extension holds at
    /// most one decode in memory. Overridable for tests.
    var imageQueue = DispatchQueue(label: "com.klaviyo.carousel.images", qos: .userInitiated)

    /// Decodes a card image from its attachment at a pixel size and scale. Overridable for tests.
    var loadImage: (URL, CGSize, CGFloat) -> UIImage? = CarouselImageLoader.image(at:pixelSize:scale:)

    /// The App Group defaults the card-tap handoff is written to. Overridable for tests.
    var appGroupDefaults: () -> UserDefaults? = {
        guard let appGroup = Bundle.main.object(forInfoDictionaryKey: appGroupInfoDictionaryKey) as? String else {
            return nil
        }
        return UserDefaults(suiteName: appGroup)
    }

    /// Opens the app as a body tap. Overridable for tests, since `extensionContext` is system-provided.
    var performDefaultAction: (KlaviyoCarouselViewController) -> Void = { controller in
        controller.extensionContext?.performNotificationDefaultAction()
    }

    deinit {
        // Queued decodes for a dismissed notification would otherwise still run, then be discarded.
        imageLoad.cancel()
    }

    override open func viewDidLoad() {
        super.viewDidLoad()

        if #available(iOS 14.0, *), usesSwiftUIBody {
            installSwiftUIBody()
        } else {
            installUIKitBody()
        }
    }

    // MARK: - Private Methods

    @available(iOS 14.0, *)
    private func installSwiftUIBody() {
        bodyModel.onTap = { [weak self] card in self?.tap(card) }
        let host = CarouselHostingController(model: bodyModel)
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        host.didMove(toParent: self)
    }

    // iOS 13 body
    private func installUIKitBody() {
        scrollView.isPagingEnabled = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.delegate = self
        scrollView.accessibilityIdentifier = "carousel_scroll_view"

        pageStack.axis = .horizontal
        pageStack.distribution = .fillEqually
        pageStack.alignment = .top
        pageStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(pageStack)

        pageControl.hidesForSinglePage = true
        pageControl.currentPageIndicatorTintColor = .label
        pageControl.pageIndicatorTintColor = .tertiaryLabel
        pageControl.addTarget(self, action: #selector(pageControlChanged), for: .valueChanged)
        pageControl.accessibilityIdentifier = "carousel_page_control"

        [scrollView, pageControl].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview($0)
        }

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: pageControl.topAnchor),

            pageStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            pageStack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            pageStack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            pageStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            pageStack.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor),

            pageControl.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            pageControl.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            pageControl.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            pageControl.heightAnchor.constraint(equalToConstant: CarouselLayout.pageControlHeight)
        ])
    }

    open func didReceive(_ notification: UNNotification) {
        let content = notification.request.content
        requestIdentifier = notification.request.identifier

        // The carousel category has no actions, so each notification sets its own buttons. A shared
        // category's actions would be overwritten by whichever carousel push arrived last.
        let buttons = KlaviyoActionButtonParser.parseActionButtons(from: content.userInfo) ?? []
        extensionContext?.notificationActions = KlaviyoActionButtonParser.createActions(from: buttons)

        guard let cards = CarouselCard.cards(from: content) else {
            if #available(iOS 14.0, *) {
                Logger.carousel.warning("Notification has no valid carousel cards; showing no carousel.")
            }
            show([])
            return
        }
        show(cards)
    }

    func show(_ cards: [CarouselCard]) {
        loadViewIfNeeded()
        layout = CarouselLayout(cards: cards, fullTextHeight: CarouselMetrics.textHeight(for: traitCollection))

        if usesSwiftUIBody {
            bodyModel.cards = cards
            bodyModel.images = [:]
            bodyModel.page = 0
            bodyModel.textHeight = layout.textHeight
        } else {
            showUIKitCards(cards)
        }

        let width = view.bounds.width
        preferredContentSize = CGSize(width: width, height: cards.isEmpty ? 0 : layout.contentHeight(forWidth: width))
        loadImages(for: cards, cardWidth: width)
    }

    // iOS 13 body
    private func showUIKitCards(_ cards: [CarouselCard]) {
        let traits = traitCollection
        cardViews.forEach { $0.removeFromSuperview() }
        cardViews = cards.enumerated().map { index, card in
            CarouselCardView(
                card: card,
                index: index,
                count: cards.count,
                textHeight: layout.textHeight,
                traits: traits
            )
        }
        for cardView in cardViews {
            pageStack.addArrangedSubview(cardView)
            cardView.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor).isActive = true
            cardView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(cardTapped)))
        }

        pageControl.numberOfPages = cardViews.count
        pageControl.currentPage = 0
        scrollView.contentOffset = .zero
    }

    /// Decodes each card's image on ``imageQueue`` and sets it on the card's view, cancelling any load
    /// still running for cards an earlier ``show(_:)`` displayed.
    ///
    /// The queued work captures no views and only a weak `self`, used back on the main thread, so a
    /// view can never be released, or a test seam read, off the main thread.
    private func loadImages(for cards: [CarouselCard], cardWidth: CGFloat) {
        imageLoad.cancel()
        let token = CarouselImageLoadToken()
        imageLoad = token

        let scale = traitCollection.displayScale > 0 ? traitCollection.displayScale : UIScreen.main.scale
        let pixelSize = CarouselImageLoader.pixelSize(forCardWidth: cardWidth, displayScale: scale)
        let loadImage = loadImage
        for card in cards {
            guard let url = card.imageURL else { continue }
            let position = card.position
            imageQueue.async { [weak self] in
                guard !token.isCancelled else { return }
                let image = loadImage(url, pixelSize, scale)
                DispatchQueue.main.async {
                    guard !token.isCancelled else { return }
                    self?.setImage(image, forCardAt: position)
                }
            }
        }
    }

    private func setImage(_ image: UIImage?, forCardAt position: Int) {
        guard let image else {
            if #available(iOS 14.0, *) {
                Logger.carousel.debug("Card \(position) image couldn't be decoded; showing a placeholder.")
            }
            return
        }
        if usesSwiftUIBody {
            bodyModel.images[position] = image
        } else {
            cardViews.first { $0.card.position == position }?.image = image
        }
    }

    // iOS 13 body
    @objc
    private func cardTapped(_ gesture: UITapGestureRecognizer) {
        guard let cardView = gesture.view as? CarouselCardView else { return }
        tap(cardView.card)
    }

    /// Hands the tapped card to the app through the App Group, then opens the app as a body tap.
    /// Without an App Group the app still opens, but at the notification's own link.
    func tap(_ card: CarouselCard) {
        if let defaults = appGroupDefaults() {
            CarouselTapHandoff.write(position: card.position, requestIdentifier: requestIdentifier, defaults: defaults)
        } else if #available(iOS 14.0, *) {
            Logger.carousel.warning("No '\(Self.appGroupInfoDictionaryKey)' App Group; the card's link can't reach the app.")
        }
        performDefaultAction(self)
    }

    // iOS 13 body
    @objc
    private func pageControlChanged() {
        let offset = CGFloat(pageControl.currentPage) * scrollView.bounds.width
        scrollView.setContentOffset(CGPoint(x: offset, y: 0), animated: true)
    }
}

// iOS 13 body
extension KlaviyoCarouselViewController: UIScrollViewDelegate {
    public func scrollViewDidScroll(_ scrollView: UIScrollView) {
        pageControl.currentPage = layout.page(forOffset: scrollView.contentOffset.x, pageWidth: scrollView.bounds.width)
    }
}
