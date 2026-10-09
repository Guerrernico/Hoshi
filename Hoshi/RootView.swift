//
//  RootView.swift
//  Hoshi
//
//  Top-level switch between Hoshi's two sections — see AppMode.swift. The
//  switch plays the particle burst ported from Eclipse-main (see
//  Views/AppModeSwitchTransition.swift); the content underneath swaps
//  instantly (.transition(.identity), no cross-fade) rather than keeping
//  both sections mounted together for any stretch of the animation — with
//  both now carrying the real native Liquid Glass tab bar, having two of
//  that continuously-rendered effect alive together is what was actually
//  causing the stutter reported after the native tab bar migration, not
//  the specific transition curve.
//
//  MangaComicsRootView used to carry a circular-wave *mask* transition
//  instead of the fade/scale — confirmed (by testing) to freeze that
//  section's own content size across device rotation for as long as it
//  stayed mounted, evidently something about wrapping real, persistent
//  content in a custom Animatable ViewModifier + .mask() via
//  .transition(.modifier(active:identity:)), not specific to what that
//  modifier actually drew (a fix that made it draw nothing at rest didn't
//  help either). Swapped to a plain, built-in SwiftUI transition, which
//  doesn't have this problem.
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
            // A hard cut, not a cross-fade — both sections' tab bars carry
            // the real native Liquid Glass now (a continuously-rendered
            // live effect), and any transition style that keeps the
            // outgoing section mounted alongside the incoming one for even
            // a fraction of a second means two of those live effects
            // running at once, which is what was actually stuttering (a
            // first attempt that only dropped the accompanying .scale()
            // wasn't enough — the overlap itself was the cost, not the
            // transform). The swap underneath is instant; the burst overlay
            // below, unchanged, is what sells it as a transition rather
            // than a jump cut.
            if appMode.section == .mangaAndComics {
                MangaComicsRootView()
                    .transition(.identity)
                    .zIndex(1)
            } else {
                ContentView()
                    .transition(.identity)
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
