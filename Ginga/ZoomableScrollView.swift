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
//  Sized to exactly fill the page at zoomScale 1: edges pinned to the
//  scroll view's own CONTENT layout guide (what UIScrollView actually
//  measures `contentSize` from and transforms when zooming — pinning to
//  the FRAME guide instead, an earlier version of this file's mistake,
//  left `contentSize` stuck at the frame size no matter the zoom, which is
//  exactly what made every pinch zoom toward the scroll view's origin
//  (0,0) — the top-left corner — instead of anchoring at the pinch point),
//  with width/height additionally constrained to match the FRAME guide so
//  that natural/unzoomed size is "exactly fills the screen" rather than
//  some intrinsic content size. Zooming in is what grows the content past
//  the frame, same as any other Auto-Layout-driven zooming scroll view.
//
//  Why this doesn't fight the TabView it lives inside: a UIScrollView with
//  minimumZoomScale 1 and content exactly the size of its own frame has
//  nothing to pan at zoomScale 1 — a horizontal drag has no scrollable
//  content to move, so it passes through untouched to the paging view
//  controller TabView(.page) is built on, the same relationship a UIKit
//  photo viewer's zoom already has with the page view controller hosting
//  it. Once zoomed in, panning is free until it reaches the content's own
//  edge — alwaysBounceHorizontal/Vertical are off, so a pan that's already
//  at that edge has nothing left to do and (same reasoning as at
//  zoomScale 1) passes through to the TabView instead of rubber-banding;
//  a second, separate swipe in that same direction is what the TabView
//  then reads as "turn the page" — no custom edge-detection needed, this
//  is the same gesture hand-off either way. MangaReaderView's own
//  isCurrent-driven resetZoom binding is what then snaps the new page
//  back to 1x after the page actually changes.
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

        // Edges pinned to the CONTENT layout guide (see the file header for
        // why FRAME was wrong), width/height pinned to the FRAME guide so
        // the natural/unzoomed size is exactly the screen.
        NSLayoutConstraint.activate([
            hosting.view.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            hosting.view.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            hosting.view.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
            hosting.view.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor)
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
