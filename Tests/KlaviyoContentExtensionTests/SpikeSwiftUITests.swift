//
//  SpikeSwiftUITests.swift
//  PUSH-2168 spike harness: renders, measures. Not for merge.
//

@testable import KlaviyoContentExtension
import SnapshotTesting
import SwiftUI
import XCTest

private let out = "/private/tmp/claude-502/s/225572305361/scratchpad/shots"

@MainActor
@available(iOS 14.0, *)
final class SpikeSwiftUITests: XCTestCase {
    private let files = TemporaryFiles()

    private func cards(count: Int = 5, long: Bool = true, pixel: CGSize = CGSize(width: 4000, height: 3000)) throws -> [CarouselCard] {
        var urls: [String: URL] = [:]
        var defs: [[String: Any]] = []
        for p in 1...count {
            urls["card-\(p)"] = try CarouselImageFixtures.solidFile(size: pixel, files: files)
            var d: [String: Any] = ["image_url": "https://x/\(p).jpg", "title": "Card \(p) title", "action": "open_app"]
            if long { d["description"] = "A long description line that should wrap onto a second line and then truncate if it goes past two lines of text." }
            defs.append(d)
        }
        return try XCTUnwrap(CarouselCard.cards(from: CarouselFixtures.userInfo(cards: defs), attachmentURLs: urls))
    }

    /// Hosts the controller in a window, optionally under an overridden trait collection.
    private func host(width: CGFloat, category: UIContentSizeCategory = .large, dark: Bool = false, hosted: Bool = true,
                      cards: [CarouselCard]) -> (UIWindow, KlaviyoCarouselViewController, UIViewController) {
        let controller = KlaviyoCarouselViewController()
        controller.prefersHostedBody = hosted
        let parent = UIViewController()
        parent.view.backgroundColor = dark ? UIColor(white: 0.17, alpha: 1) : UIColor(white: 0.93, alpha: 1)
        parent.addChild(controller)
        parent.view.addSubview(controller.view)
        controller.didMove(toParent: parent)
        parent.overrideUserInterfaceStyle = dark ? .dark : .light
        parent.setOverrideTraitCollection(UITraitCollection(preferredContentSizeCategory: category), forChild: controller)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 1000))
        window.rootViewController = parent
        window.makeKeyAndVisible()
        parent.view.frame = window.bounds
        controller.view.frame = CGRect(x: 0, y: 200, width: width, height: 100)
        controller.show(cards)
        controller.view.frame.size.height = controller.preferredContentSize.height
        window.layoutIfNeeded()
        return (window, controller, parent)
    }

    private func settle(_ seconds: Double = 0.6) async {
        controllerDrain()
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
    }
    private func controllerDrain() { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }

    private func shot(_ controller: KlaviyoCarouselViewController, _ name: String) {
        let size = controller.view.bounds.size
        let renderer = UIGraphicsImageRenderer(size: size)
        let bg = controller.parent?.view.backgroundColor ?? .white
        let img = renderer.image { ctx in
            bg.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
            controller.view.layer.render(in: ctx.cgContext)
        }
        try? img.pngData()?.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
    }

    // Q1 + Q3: screenshots light/dark; sizes
    func testRender() async throws {
        let cs = try cards()
        for dark in [false, true] {
            let (w, c, _) = host(width: 375, dark: dark, cards: cs)
            await settle(1.0)
            shot(c, "tab_\(dark ? "dark" : "light")_375")
            _ = w
        }
        let (_, u, _) = host(width: 375, hosted: false, cards: cs)
        await settle(1.0)
        shot(u, "uikit_light_375")
    }

    // Q3
    func testHeights() async throws {
        let cs = try cards()
        let cats: [UIContentSizeCategory] = [.extraSmall, .large, .extraExtraExtraLarge, .accessibilityMedium, .accessibilityExtraExtraExtraLarge]
        for width in [320.0, 375, 414, 600] {
            for cat in cats {
                let (_, c, _) = host(width: width, category: cat, cards: cs)
                await settle(0.8)
                let preferred = c.preferredContentSize.height
                let layout = CarouselLayout(cards: cs, fullTextHeight: CarouselCardView.textHeight(for: c.traitCollection))
                // natural height of a standalone SwiftUI card (image + text + dots reserve), same cap
                let model = CarouselBodyModel(); model.cards = cs; model.textHeight = layout.textHeight
                let natural = UIHostingController(rootView: CarouselCardSwiftUIView(card: cs[0], index: 0, count: 5, image: nil, textHeight: layout.textHeight) {}
                    .modifier(TestCap()))
                let nat = natural.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
                // text natural height at the capped size, no fixed frame
                let t = UIHostingController(rootView: VStack(alignment: .leading, spacing: 2) {
                    Text("Card 1 title").font(.headline).lineLimit(1)
                    Text("A long description line that should wrap onto a second line and then truncate if it goes past two lines of text. more more more more").font(.subheadline).lineLimit(2)
                }.padding(.top, 8).padding(.horizontal, 12).modifier(TestCap()))
                t.view.frame = CGRect(x: 0, y: 0, width: width, height: 10)
                let tw = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 500)); 
                let p = UIViewController(); p.addChild(t); p.view.addSubview(t.view); t.didMove(toParent: p)
                p.setOverrideTraitCollection(UITraitCollection(preferredContentSizeCategory: cat), forChild: t)
                tw.rootViewController = p; tw.makeKeyAndVisible()
                let textH = t.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
                print("SPIKEQ3 w=\(width) cat=\(cat.rawValue.suffix(12)) preferred=\(preferred) formula=\(layout.contentHeight(forWidth: width)) swiftuiNaturalCard=\(nat) reservedText=\(layout.textHeight) swiftuiNaturalText=\(textH)")
            }
        }
    }

    // Q2: safe area
    func testSafeArea() async throws {
        let cs = try cards()
        let (_, c, parent) = host(width: 375, cards: cs)
        parent.additionalSafeAreaInsets = UIEdgeInsets(top: 44, left: 30, bottom: 34, right: 30)
        await settle(0.8)
        shot(c, "safearea_insets_375")
        print("SPIKEQ2 controller.view.safeAreaInsets=\(c.view.safeAreaInsets) child[0].safeAreaInsets=\(c.children.first?.view.safeAreaInsets ?? .zero) hostBg=\(String(describing: c.children.first?.view.backgroundColor))")
    }

    // Q5
    private func dump(_ obj: NSObject, _ depth: Int = 0, _ lines: inout [String]) {
        guard depth < 12 else { return }
        let pad = String(repeating: " ", count: depth)
        if obj.isAccessibilityElement {
            let tr = (obj.accessibilityTraits.rawValue)
            lines.append("\(pad)EL \(type(of: obj)) label=\(obj.accessibilityLabel ?? "nil") id=\(((obj as? UIAccessibilityIdentification)?.accessibilityIdentifier) ?? (obj.value(forKey: "accessibilityIdentifier") as? String ?? "nil")) button=\(obj.accessibilityTraits.contains(.button)) adjustable=\(obj.accessibilityTraits.contains(.adjustable)) value=\(obj.accessibilityValue ?? "nil") traits=\(tr)")
        }
        if let els = obj.accessibilityElements as? [NSObject], !els.isEmpty { els.forEach { dump($0, depth + 1, &lines) } }
        else if obj.accessibilityElementCount() != NSNotFound, obj.accessibilityElementCount() > 0 {
            for i in 0..<obj.accessibilityElementCount() { if let e = obj.accessibilityElement(at: i) as? NSObject { dump(e, depth + 1, &lines) } }
        } else if let v = obj as? UIView { v.subviews.forEach { dump($0, depth + 1, &lines) } }
    }
    func testA11y() async throws {
        let cs = try cards(count: 3)
        for hosted in [false, true] {
            let (_, c, _) = host(width: 375, hosted: hosted, cards: cs)
            await settle(1.0)
            var lines: [String] = []
            dump(c.view, 0, &lines)
            print("SPIKEQ5 hosted=\(hosted)\n" + lines.joined(separator: "\n"))
        }
    }
    func testSnapshotStrategy() async throws {
        let cs = try cards(count: 3, pixel: CGSize(width: 800, height: 600))
        let controller = KlaviyoCarouselViewController()
        controller.show(cs)
        controller.view.frame = CGRect(x: 0, y: 0, width: 375, height: controller.preferredContentSize.height)
        await settle(1.0)
        withSnapshotTesting(record: .all) {
            assertSnapshot(of: controller.view, as: .image(precision: 0.98), named: "swiftui_hosted", file: #filePath, testName: "spike")
        }
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("__Snapshots__/SpikeSwiftUITests/spike.swiftui_hosted.png")
        print("SPIKEQ6 snapshot exists=\(FileManager.default.fileExists(atPath: url.path)) size=\((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) ?? 0)")
        try? FileManager.default.copyItem(at: url, to: URL(fileURLWithPath: "\(out)/snapshottesting.png"))
    }
    func testLegacyCap() async throws {
        CappedTextSize.forceLegacy = true; defer { CappedTextSize.forceLegacy = false }
        let cs = try cards(count: 3)
        for cat in [UIContentSizeCategory.large, .accessibilityMedium, .accessibilityExtraExtraExtraLarge] {
            let (_, c, _) = host(width: 375, category: cat, cards: cs)
            await settle(1.0)
            shot(c, "legacycap_\(cat.rawValue.suffix(12))")
        }
    }
    func testDynamicType() async throws {
        let cs = try cards(count: 3)
        for cat in [UIContentSizeCategory.extraSmall, .accessibilityMedium, .accessibilityExtraExtraExtraLarge] {
            for hosted in [false, true] {
                let (_, c, _) = host(width: 375, category: cat, hosted: hosted, cards: cs)
                await settle(1.0)
                shot(c, "dt_\(hosted ? "swiftui" : "uikit")_\(cat.rawValue.suffix(12))")
            }
        }
    }

    // Q4: run each in its own process via -only-testing
    private func footprint() -> Double {
        var info = task_vm_info_data_t(); var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        return r == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
    }
    private func memory(hosted: Bool) async throws {
        var cs: [CarouselCard] = []
        try autoreleasepool { cs = try cards(pixel: CGSize(width: 6000, height: 4000)) }
        await settle(1.0)
        let before = footprint()
        let (_, c, _) = host(width: 390, hosted: hosted, cards: cs)
        var peak = footprint()
        for _ in 0..<10 { await settle(0.4); peak = max(peak, footprint()) }
        // swipe through all pages
        if hosted { if let m = Mirror(reflecting: c).children.first(where: { $0.label == "hostedModel" })?.value as? CarouselBodyModel { for i in 0..<5 { m.page = i; await settle(0.4); peak = max(peak, footprint()) } } }
        else { for i in 0..<5 { (c.view.subviews.first as? UIScrollView)?.setContentOffset(CGPoint(x: CGFloat(i) * 390, y: 0), animated: false); await settle(0.4); peak = max(peak, footprint()) } }
        print("SPIKEQ4 hosted=\(hosted) before=\(before)MB after=\(footprint())MB peak=\(peak)MB delta=\(footprint() - before)MB")
    }
    func testMemoryUIKit() async throws { try await memory(hosted: false) }
    func testMemorySwiftUI() async throws { try await memory(hosted: true) }
}

private struct TestCap: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 15.0, *) { content.dynamicTypeSize(...DynamicTypeSize.accessibility1) } else { content }
    }
}
