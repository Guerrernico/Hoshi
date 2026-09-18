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
//  Sizing: an earlier version manually measured the hosted content's
//  natural size via a GeometryReader and set the hosting view's frame
//  from that — which doesn't actually work, because a GeometryReader only
//  ever reports back the size IT was given by the surrounding layout, not
//  some independently-discovered "ideal" size. Seeding that frame with a
//  1pt-tall starting guess (so the initial layout pass wasn't at zero
//  width) meant the content was laid out — and thus measured — inside a
//  1pt-tall box forever after, a circular dependency that left the whole
//  reader stuck rendering nothing (a black screen, nothing loaded). Auto
//  Layout, pinning the hosted view to the scroll view's own
//  content/frame layout guides, is what actually lets a UIHostingController
//  size itself correctly for a fixed width — that's what this does now,
//  plus `sizingOptions = [.intrinsicContentSize]` (iOS 16+) so it keeps
//  re-measuring as page images finish loading and change the content's
//  height, not just once up front.
//

import SwiftUI
import UIKit

struct ZoomableScrollView<Content: View>: UIViewRepresentable {
    var maxZoomScale: CGFloat = 4
    /// Set to true to snap back to 1x (e.g. on chapter change) — flipped
    /// back to false automatically once applied.
    @Binding var resetZoom: Bool
    /// Set (non-nil) to nudge the current scroll position by this many
    /// points — used to restore a bookmarked page on first open, where the
    /// exact offset isn't known ahead of time (page heights are still
    /// settling in as images load) so MangaReaderView applies it a few
    /// times in a row as its own estimate improves, rather than needing
    /// this view to know anything about "pages" itself. Reset to nil
    /// automatically once applied.
    @Binding var scrollOffsetDelta: CGFloat?
    @ViewBuilder var content: () -> Content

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
        // Reader is meant to be edge-to-edge (Color.black.ignoresSafeArea()
        // behind it already) — the default .automatic here was leaving an
        // extra gap of scrollable space below the last page, tall enough
        // to look like a stray solid bar covering the bottom of the screen
        // (and, sitting right where it does, the page-counter pill too).
        scrollView.contentInsetAdjustmentBehavior = .never

        let hosting = UIHostingController(rootView: content())
        hosting.view.backgroundColor = .clear
        hosting.sizingOptions = [.intrinsicContentSize]
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        hosting.view.insetsLayoutMarginsFromSafeArea = false

        context.coordinator.scrollView = scrollView
        context.coordinator.hostingController = hosting
        scrollView.addSubview(hosting.view)

        // Pinning to the scroll view's own layout guides (not the scroll
        // view itself) is what makes it derive `contentSize` from the
        // hosted view's Auto-Layout-computed size automatically — a fixed
        // width (matching the visible frame) so the content lays out at
        // one known width and reports back whatever height it needs.
        NSLayoutConstraint.activate([
            hosting.view.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            hosting.view.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            hosting.view.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor)
        ])

        return scrollView
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {
        context.coordinator.hostingController?.rootView = content()

        if resetZoom {
            if scrollView.zoomScale != 1 {
                scrollView.setZoomScale(1, animated: false)
            }
            DispatchQueue.main.async { self.resetZoom = false }
        }

        if let delta = scrollOffsetDelta {
            var offset = scrollView.contentOffset
            offset.y += delta
            let maxY = max(0, scrollView.contentSize.height - scrollView.bounds.height)
            offset.y = min(max(offset.y, 0), maxY)
            scrollView.setContentOffset(offset, animated: false)
            DispatchQueue.main.async { self.scrollOffsetDelta = nil }
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var scrollView: UIScrollView?
        var hostingController: UIHostingController<Content>?

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            hostingController?.view
        }
    }
}
