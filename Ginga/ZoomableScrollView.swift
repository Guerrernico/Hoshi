//
//  ZoomableScrollView.swift
//  Hoshi
//
//  Pinch-to-zoom (anchored exactly at the pinch point) + pan while zoomed
//  for a single manga/comic page inside MangaReaderView's page-by-page
//  TabView — a real UIScrollView under the hood, same reason as before:
//  SwiftUI's own MagnificationGesture never reports where the pinch is
//  centered, and .scaleEffect doesn't grow the surrounding scrollable
//  region to pan beyond the original bounds. Also handles double-tap to
//  zoom in/out, centered on the tap point.
//
//  Sized to exactly fill the page (pinned to the scroll view's own FRAME
//  layout guide, not its content guide, with no intrinsic-size measuring)
//  instead of growing to fit a tall column of every page at once — the
//  reader now pages through one at a time instead of scrolling
//  continuously, so there's no "natural height" to measure anymore, only
//  "however big the screen is".
//
//  Why this doesn't fight the TabView it lives inside: a UIScrollView with
//  minimumZoomScale 1 and content exactly the size of its own frame has
//  nothing to pan at zoomScale 1 — a horizontal drag has no scrollable
//  content to move, so it passes through untouched to the paging view
//  controller TabView(.page) is built on, the same relationship a UIKit
//  photo viewer's zoom already has with the page view controller hosting
//  it. Only once actually zoomed in does this view's own panning take
//  over.
//

import SwiftUI
import UIKit

struct ZoomableScrollView<Content: View>: UIViewRepresentable {
    var maxZoomScale: CGFloat = 4
    /// Set to true to snap back to 1x (e.g. once this page stops being the
    /// one on screen) — flipped back to false automatically once applied.
    @Binding var resetZoom: Bool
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
        scrollView.alwaysBounceHorizontal = false
        scrollView.alwaysBounceVertical = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.backgroundColor = .clear
        scrollView.contentInsetAdjustmentBehavior = .never

        let hosting = UIHostingController(rootView: content())
        hosting.view.backgroundColor = .clear
        hosting.view.translatesAutoresizingMaskIntoConstraints = false

        context.coordinator.scrollView = scrollView
        context.coordinator.hostingController = hosting
        scrollView.addSubview(hosting.view)

        // Pinned to the scroll view's own FRAME (not content) layout guide
        // on every edge — the page always starts out exactly the size of
        // the screen, so zoomScale 1 has no extra scrollable space at all;
        // zooming in is what grows the pannable area beyond it.
        NSLayoutConstraint.activate([
            hosting.view.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor),
            hosting.view.topAnchor.constraint(equalTo: scrollView.frameLayoutGuide.topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: scrollView.frameLayoutGuide.bottomAnchor)
        ])

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)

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
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var scrollView: UIScrollView?
        var hostingController: UIHostingController<Content>?

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            hostingController?.view
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let scrollView else { return }
            if scrollView.zoomScale > scrollView.minimumZoomScale {
                scrollView.setZoomScale(scrollView.minimumZoomScale, animated: true)
                return
            }
            let targetScale = min(scrollView.maximumZoomScale, 2.5)
            let point = gesture.location(in: hostingController?.view)
            let size = CGSize(width: scrollView.bounds.width / targetScale, height: scrollView.bounds.height / targetScale)
            let origin = CGPoint(x: point.x - size.width / 2, y: point.y - size.height / 2)
            scrollView.zoom(to: CGRect(origin: origin, size: size), animated: true)
        }
    }
}
