// CI-only diagnostics, never for a pull request: where does the first line page in a test process spend its time?
import AnnotationsService
import ImageService
import NoorUI
import QuranKit
import SwiftUI
import UIKit
import XCTest
@testable import QuranImageFeature

@MainActor
final class LinePageColdStartTimingTests: XCTestCase {
    func testColdTimeline() async throws {
        try await timeline(label: "cold")
    }

    func testColdTimelineAfterInkWarmUp() async throws {
        let start = CFAbsoluteTimeGetCurrent()
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(x: 10, y: 10, width: 20, height: 20))
        }
        let controller = UIHostingController(rootView: Image(uiImage: image).invertThemedColorIfNeeded())
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        controller.view.layoutIfNeeded()
        try await Task.sleep(nanoseconds: 300_000_000)
        log("warm-up", String(format: "rendering one small image with the ink modifier took %.3f s", CFAbsoluteTimeGetCurrent() - start))
        window.isHidden = true
        try await timeline(label: "after-ink-warm-up")
    }

    private func timeline(label: String) async throws {
        let animationsWereEnabled = UIView.areAnimationsEnabled
        UIView.setAnimationsEnabled(false)
        defer { UIView.setAnimationsEnabled(animationsWereEnabled) }
        let t0 = CFAbsoluteTimeGetCurrent()
        func stamp(_ what: String) {
            log(label, String(format: "%6.3f s  ", CFAbsoluteTimeGetCurrent() - t0) + what)
        }

        let reading = Reading.hafs_1441
        let metrics = try XCTUnwrap(reading.linePageMetrics)
        let page = reading.quran.pages[0]
        let ayah = page.quran.suras[0].verses[5]
        let root = try makeLinePageFiles(metrics: metrics)
        defer { try? FileManager.default.removeItem(at: root) }
        stamp("made the line page files")

        let overlayService = VerseOverlayService()
        overlayService.overlays.navigationTarget = ayah
        let model = ContentLineViewModel(
            reading: reading,
            page: page,
            linePageAssetService: LinePageAssetService(
                readingDirectory: root, metrics: metrics, quran: reading.quran, ayahMarkerURL: nil
            ),
            overlayService: overlayService
        )
        #if QURAN_SYNC
        let view = ContentLineView(viewModel: model, onAyahReadingBookmarkTap: { _, _ in }, onPageReadingBookmarkTap: { _ in })
        #else
        let view = ContentLineView(viewModel: model)
        #endif
        let controller = UIHostingController(rootView: view.ignoresSafeArea())
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 800, height: 300))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        controller.view.layoutIfNeeded()
        defer { window.isHidden = true }
        stamp("hosted the view")

        let scrollView = findScrollView(in: controller.view)
        var milestones: [String] = []
        var lastPoll = CFAbsoluteTimeGetCurrent()
        var longestGap = 0.0
        var longestGapEnd = 0.0
        func reach(_ name: String, _ condition: Bool) {
            if condition, !milestones.contains(name) {
                milestones.append(name)
                stamp(name)
            }
        }
        while CFAbsoluteTimeGetCurrent() - t0 < 30 {
            let now = CFAbsoluteTimeGetCurrent()
            if now - lastPoll > longestGap {
                longestGap = now - lastPoll
                longestGapEnd = now - t0
            }
            lastPoll = now
            reach("assets loaded", model.assets != nil)
            reach("geometry loaded", !model.geometryData.highlightSpans.isEmpty)
            reach("scrollToVerse set", model.scrollToVerse == ayah)
            reach("scrolled", (scrollView?.contentOffset.y ?? 0) > 0)
            if milestones.count == 4 {
                break
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        stamp(
            String(format: "done; longest gap between 10 ms main-actor polls: %.3f s, ending at %.3f s; ", longestGap, longestGapEnd)
                + "offset \(scrollView?.contentOffset ?? .zero)"
        )
    }

    private func log(_ label: String, _ message: String) {
        print("[timing] [\(label)] \(message)")
    }

    private func findScrollView(in view: UIView) -> UIScrollView? {
        if let scrollView = view as? UIScrollView { return scrollView }
        return view.subviews.lazy.compactMap { self.findScrollView(in: $0) }.first
    }
}
