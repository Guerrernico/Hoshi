//
//  ZoomableScrollView.swift
//  Hoshi
//
//  Pinch-to-zoom for MangaReaderView, anchored exactly at the pinch point
//  and free to pan anywhere across the zoomed content while still
//  scrolling through pages — none of which SwiftUI's own
//  MagnificationGesture + .scaleEffect can actually do: that gesture
//  never reports where the pinch is centered at all (only a scale
//  factor), and .scaleEffect is a purely visual transform that doesn't
//  grow the surrounding ScrollView's scrollable region to match, so
//  panning past the original (unzoomed) bounds is impossible with it.
//  A real UIScrollView keeps `contentSize` and `zoomScale` in sync
//  automatically and anchors pinches at the touch point on its own — the
//  same mechanism every UIKit photo viewer already uses — so this wraps
//  one via UIViewRepresentable instead of trying to reimplement that by
//  hand.
//
//  This replaces SwiftUI's own ScrollView for the reader entirely (not
//  just a zoom layered on top of it) — both the normal page-to-page
//  vertical scroll and the zoom/pan need to be the same UIScrollView for
//  "keep scrolling through pages while staying zoomed in" to work at
//  all. One real cost: content hosted this way can't use LazyVStack's
//  laziness (a LazyVStack only defers rendering based on a SwiftUI
//  ScrollView ancestor, which this isn't) — MangaReaderView uses a plain
//  VStack here instead, which is fine given pages are already fetched
//  eagerly (see prefetchPages) regardless of whether their views are lazy.
//

import SwiftUI
import UIKit

private struct ContentSizePreferenceKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        value = nextValue()
    }
}

struct ZoomableScrollView<Content: View>: UIViewRepresentable {
    var maxZoomScale: CGFloat = 4
    /// Set to true to snap back to 1x (e.g. on chapter change) — flipped
    /// back to false automatically once applied.
    @Binding var resetZoom: Bool
    @ViewBuilder var content: () -> Content

    /// The actual hosted content — content() plus an invisible
    /// GeometryReader reporting its own natural size back to the
    /// Coordinator, which is how the UIScrollView's `contentSize` (and
    /// the hosting view's own frame) get kept in sync as pages load in
    /// and change the total height. Wrapped in AnyView since this and
    /// `content()` alone aren't the same static type, and the hosting
    /// controller needs one concrete type to hold onto.
    private func wrappedContent(_ coordinator: Coordinator) -> AnyView {
        AnyView(
            content()
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(key: ContentSizePreferenceKey.self, value: proxy.size)
                    }
                )
                .onPreferenceChange(ContentSizePreferenceKey.self) { size in
                    coordinator.updateContentSize(size)
                }
        )
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = UIScrollView()
        scrollView.delegate = context.coordinator
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = maxZoomScale
        scrollView.bouncesZoom = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.backgroundColor = .clear

        let hosting = UIHostingController(rootView: wrappedContent(context.coordinator))
        hosting.view.backgroundColor = .clear
        // A starting width so the very first layout pass (before the real
        // scrollView bounds are known) isn't laying everything out at
        // zero width — corrected immediately after via updateUIView's own
        // applyKnownWidth call once the real bounds exist.
        hosting.view.frame = CGRect(x: 0, y: 0, width: UIScreen.main.bounds.width, height: 1)

        context.coordinator.scrollView = scrollView
        context.coordinator.hostingController = hosting
        scrollView.addSubview(hosting.view)

        return scrollView
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {
        context.coordinator.hostingController?.rootView = wrappedContent(context.coordinator)
        context.coordinator.applyKnownWidth(scrollView.bounds.width)

        if resetZoom {
            if scrollView.zoomScale != 1 {
                scrollView.setZoomScale(1, animated: false)
            }
            DispatchQueue.main.async { self.resetZoom = false }
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var scrollView: UIScrollView?
        var hostingController: UIHostingController<AnyView>?
        private var lastKnownWidth: CGFloat = 0
        private var lastKnownHeight: CGFloat = 0

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            hostingController?.view
        }

        func applyKnownWidth(_ width: CGFloat) {
            guard width > 0, width != lastKnownWidth else { return }
            lastKnownWidth = width
            applyFrame()
        }

        func updateContentSize(_ size: CGSize) {
            guard size.height > 0, size.height != lastKnownHeight else { return }
            lastKnownHeight = size.height
            applyFrame()
        }

        private func applyFrame() {
            guard let scrollView, let hostingController, lastKnownWidth > 0, lastKnownHeight > 0 else { return }
            let newSize = CGSize(width: lastKnownWidth, height: lastKnownHeight)
            if hostingController.view.frame.size != newSize {
                hostingController.view.frame = CGRect(origin: .zero, size: newSize)
            }
            if scrollView.contentSize != newSize {
                scrollView.contentSize = newSize
            }
        }
    }
}
