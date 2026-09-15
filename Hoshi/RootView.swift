//
//  RootView.swift
//  Hoshi
//
//  Top-level switch between Hoshi's two sections — see AppMode.swift. The
//  switch itself plays the circular-wave transition ported from Eclipse-main
//  (see Views/AppModeSwitchTransition.swift): MangaComicsRootView always
//  carries the animated wipe, ContentView always stays static underneath,
//  which is what makes the same transition pair read correctly in both
//  switch directions.
//
//  RootView's own frame (in `.global` coordinates) is measured once here,
//  outside the transitioning content, and used to turn the switch button's
//  global tap position into a point relative to this view. That resolved
//  origin/size pair is handed to the transition and the burst overlay as
//  plain values — neither one re-derives it via its own GeometryReader, which
//  is what used to hang the app on tap (see AppModeSwitchTransition.swift).
//
//  `containerSize` always falls back to the screen's own bounds rather than
//  ever handing the transition a `.zero` size: a zero-sized mask hides its
//  content completely, with no way back to a screen that no longer shows the
//  switch button needed to undo it — so this can never be allowed to happen,
//  even for the one frame before the background GeometryReader below first
//  reports in.
//

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct RootView: View {
    @StateObject private var appMode = AppModeManager.shared
    @State private var rootFrame: CGRect = .zero

    private var containerSize: CGSize {
        rootFrame != .zero ? rootFrame.size : Self.screenFallbackSize
    }

    private static var screenFallbackSize: CGSize {
#if canImport(UIKit)
        UIScreen.main.bounds.size
#else
        CGSize(width: 430, height: 932)
#endif
    }

    /// The switch button's last-known position (global), resolved to a point
    /// relative to `rootFrame` — falling back to a sane top-leading spot
    /// (matching where the switch button actually sits) until the button has
    /// reported in at least once, or if `rootFrame` isn't measured yet.
    private var resolvedOrigin: CGPoint {
        let fallback = CGPoint(x: 40, y: 60)
        guard rootFrame != .zero, let origin = appMode.switchOrigin else { return fallback }
        return CGPoint(x: origin.x - rootFrame.minX, y: origin.y - rootFrame.minY)
    }

    var body: some View {
        ZStack {
            if appMode.section == .mangaAndComics {
                MangaComicsRootView()
                    // TEMPORARY: swapped from .hoshiModeWave to the same
                    // no-op transition ContentView uses, to test whether the
                    // wave transition itself (not just its mask, already
                    // ruled out) is what's freezing Manga/Comics content size
                    // across rotation. Restore once that's confirmed either
                    // way.
                    .transition(.hoshiModeStatic)
                    .zIndex(1)
            } else {
                ContentView()
                    .transition(.hoshiModeStatic)
                    .zIndex(0)
            }

            if let burst = appMode.activeBurst {
                AppModeSwitchBurstOverlay(burst: burst, containerSize: containerSize, origin: resolvedOrigin)
                    .id(burst.id)
                    .allowsHitTesting(false)
                    .zIndex(2)
            }
        }
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: AppModeRootFramePreferenceKey.self, value: proxy.frame(in: .global))
            }
        )
        .onPreferenceChange(AppModeRootFramePreferenceKey.self) { rootFrame = $0 }
        // Reverted — this was meant to stop MangaDiscoverView's search field
        // from shifting the toolbar on focus, but applying ignoresSafeArea
        // this high up (right next to this view's own GeometryReader/
        // preference-driven rootFrame tracking) turned out to correlate with
        // a much worse regression: content in the Manga/Comics section
        // getting stuck at whatever size was true on first layout and never
        // updating again on rotation. Not worth the trade — the keyboard
        // cosmetic issue needs a narrower fix that doesn't touch this level.
    }
}

#Preview {
    RootView()
}
