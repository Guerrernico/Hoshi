//
//  CustomTabBar.swift
//  Hoshi
//
//  A floating pill-shaped tab bar plus a separate circular button to its
//  right — the look of LunaNew's own tab bar once it minimizes down to
//  just that circular piece (iOS 26's `Tab(role: .search)` gets pulled out
//  into its own floating button next to the main bar) — built from
//  scratch instead of that API, since Hoshi doesn't want the
//  minimize-on-scroll behavior bundled with it: this bar's size never
//  changes, the extra button is just always its own separate circle.
//
//  Shared by both ContentView.swift (Hoshi) and MangaComicsRootView.swift
//  (Ginga) specifically so the two sections' bars are guaranteed to be the
//  same size — previously each got its own native TabView bar, sized
//  however UIKit felt like.
//
//  Wraps the real TabView's content rather than replacing TabView outright:
//  the native tab bar chrome is hidden per-tab (.toolbar(.hidden, for:
//  .tabBar), the documented way to hide it for a specific tab) and this is
//  laid into its place via .safeAreaInset(edge: .bottom) on the TabView
//  instead — so every tab's content still gets the state-preserving
//  lifecycle a real TabView gives its children. A plain `switch` over the
//  selection instead of TabView would tear down and rebuild whichever tab
//  isn't currently selected, losing its scroll position/state every time.
//
//  `onExtraButtonTap` defaults to a no-op so this stays usable without an
//  action wired up — both ContentView and MangaComicsRootView pass one
//  that opens AccountView.
//
//  Background is the real iOS 26 Liquid Glass (glassEffect, via the shared
//  glassChrome modifier) — the same look as Eclipse's native tab bar in the
//  reference screenshot — with plain `.ultraThinMaterial` as the fallback on
//  older systems. Deliberately not .hoshiFrostedBackground(): that one adds
//  a black tint on top, which is what made the bar look like a flat color.
//
//  Selecting a tab is a press-and-drag "scrub", modeled after reference
//  screenshots the user supplied of another app's bar: the same pill that
//  normally marks the current tab widens, brightens, and grows taller than
//  the bar itself the moment you hold it — poking out past its top/bottom
//  edges (see the three-layer ZStack comment in body for why the pill has
//  its own independent glassChrome call instead of sharing the bar's) —
//  and slides continuously (not snapping between fixed tab slots)
//  to stay centered under the finger as you drag — it's one continuous
//  shape living inside the bar itself, not a separate circle or lens
//  floating above it. Whichever tab(s) the widened pill currently overlaps
//  scale up in place too, with a falloff so a tab right under the finger
//  grows the most and its neighbor grows a little as the pill approaches
//  it — same idea as a Dock's hover magnification. Releasing commits
//  whichever tab is closest to the finger as the new selection, and the
//  pill springs back to its normal single-tab size and snaps to that tab's
//  slot. A quick tap (released before the hold delay, without much
//  movement) still switches immediately.
//

import SwiftUI

struct CustomTabBarItem<Tag: Hashable> {
    let icon: String
    let title: String
    let tag: Tag
}

struct CustomTabBar<Tag: Hashable>: View {
    let items: [CustomTabBarItem<Tag>]
    @Binding var selection: Tag
    let extraButtonIcon: String
    var onExtraButtonTap: () -> Void = {}

    private static var barHeight: CGFloat { 56 }
    private static var pillHeight: CGFloat { 44 }
    /// How tall the pill grows to while scrubbing — taller than the bar
    /// itself, so it visibly pokes out past its top and bottom edges
    /// instead of staying capped at the bar's own height.
    private static var scrubbingPillHeight: CGFloat { 72 }
    private static var holdToScrubDelay: UInt64 { 280_000_000 }
    private static var dragActivationDistance: CGFloat { 16 }
    /// How much wider than a single tab's slot the pill grows to while
    /// scrubbing, so it can visibly bridge two neighboring tabs.
    private static var scrubPillWidthFactor: CGFloat { 1.5 }
    private static var maxIconScale: CGFloat { 1.3 }

    @State private var pillWidth: CGFloat = 0
    @State private var isScrubbing = false
    @State private var latestDragX: CGFloat = 0
    @State private var activePressToken: UUID?

    var body: some View {
        HStack(spacing: 12) {
            // Three independent layers, bottom to top: the bar's own glass
            // background, the highlight pill, then the icons. Each glass
            // surface (the bar's, the pill's) has to be its own dedicated
            // glassChrome call on its own view — glassEffect composites
            // everything it's applied to as if embedded within the glass
            // itself, bounded to its shape, so a single glassChrome wrapping
            // all three as one unit (what this used to do) capped the pill
            // at the bar's own height no matter how tall its own frame was.
            // Kept as ZStack siblings rather than the pill living in an
            // .overlay() after the bar's glassChrome, too, since an overlay
            // added that late would render above the icons and dim them,
            // not just above the bar's background.
            ZStack {
                Color.clear
                    .glassChrome(Capsule(), enabled: true, off: Material.ultraThinMaterial)

                highlightPill

                HStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                        tabLabel(for: item, index: index)
                    }
                }
            }
            .frame(height: Self.barHeight)
            .background(
                GeometryReader { geo in
                    Color.clear
                        .onAppear { pillWidth = geo.size.width }
                        .onChange(of: geo.size.width) { newWidth in pillWidth = newWidth }
                }
            )
            .animation(.spring(response: 0.32, dampingFraction: 0.78), value: isScrubbing)
            .animation(.spring(response: 0.32, dampingFraction: 0.78), value: selection)
            .gesture(scrubGesture)

            Button(action: onExtraButtonTap) {
                Image(systemName: extraButtonIcon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: Self.barHeight, height: Self.barHeight)
                    .glassChrome(Circle(), enabled: true, off: Material.ultraThinMaterial)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    /// The one highlight shape — a normal single-slot pill behind the
    /// current selection at rest, or a wider, taller pill continuously
    /// tracking the finger's x position while scrubbing. Real
    /// `.glassEffect` only while scrubbing (same as the circular extra
    /// button next to the bar already does independently of it) — the
    /// small idle pill stays a plain tint, no need for real glass on
    /// something that subtle.
    @ViewBuilder
    private var highlightPill: some View {
        if pillWidth > 0 {
            let frame = highlightFrame
            Color.clear
                .frame(width: frame.width, height: isScrubbing ? Self.scrubbingPillHeight : Self.pillHeight)
                .glassChrome(Capsule(), enabled: isScrubbing, off: Color.white.opacity(0.12))
                .position(x: frame.x, y: Self.barHeight / 2)
        }
    }

    private func tabLabel(for item: CustomTabBarItem<Tag>, index: Int) -> some View {
        let scale = iconScale(for: index)
        return VStack(spacing: 4) {
            Image(systemName: item.icon)
                .font(.system(size: 20))
            Text(item.title)
                .font(.system(size: 10, weight: .medium))
        }
        .foregroundStyle(isIconHighlighted(index: index, item: item) ? .white : .white.opacity(0.5))
        .scaleEffect(scale)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(item.title)
    }

    // MARK: - Layout math

    private func slotCenterX(for index: Int) -> CGFloat {
        guard pillWidth > 0, !items.isEmpty else { return 0 }
        let slotWidth = pillWidth / CGFloat(items.count)
        return slotWidth * (CGFloat(index) + 0.5)
    }

    /// 0 (untouched) to 1 (dead center under the finger) — how close tab
    /// `index` is to the current scrub position, with the same falloff
    /// radius the pill's own width is based on.
    private func proximity(for index: Int) -> CGFloat {
        guard pillWidth > 0, !items.isEmpty else { return 0 }
        let slotWidth = pillWidth / CGFloat(items.count)
        let distance = abs(latestDragX - slotCenterX(for: index))
        let influenceRadius = slotWidth * (Self.scrubPillWidthFactor / 2 + 0.15)
        return max(0, 1 - distance / influenceRadius)
    }

    private func iconScale(for index: Int) -> CGFloat {
        guard isScrubbing else { return 1.0 }
        return 1 + proximity(for: index) * (Self.maxIconScale - 1)
    }

    private func isIconHighlighted(index: Int, item: CustomTabBarItem<Tag>) -> Bool {
        isScrubbing ? proximity(for: index) > 0.35 : item.tag == selection
    }

    private var highlightFrame: (x: CGFloat, width: CGFloat) {
        guard pillWidth > 0, !items.isEmpty else { return (0, 0) }
        let slotWidth = pillWidth / CGFloat(items.count)
        if isScrubbing {
            let width = slotWidth * Self.scrubPillWidthFactor
            let x = min(max(latestDragX, width / 2), pillWidth - width / 2)
            return (x, width)
        }
        let index = items.firstIndex(where: { $0.tag == selection }) ?? 0
        return (slotCenterX(for: index), max(slotWidth - 24, 10))
    }

    // MARK: - Press-and-drag "scrub" gesture

    private var scrubGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                latestDragX = value.location.x

                // Starts a one-shot delayed check the moment a touch begins;
                // activePressToken lets a later press (or this same press
                // already ending/scrubbing by then) cancel it cheaply instead
                // of needing an explicit Task handle to cancel.
                if activePressToken == nil {
                    let token = UUID()
                    activePressToken = token
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: Self.holdToScrubDelay)
                        guard activePressToken == token, !isScrubbing else { return }
                        isScrubbing = true
                    }
                }

                // Moving far enough before the hold delay elapses also
                // enters scrub mode right away, so a deliberate drag doesn't
                // have to wait out the hold timer first.
                let moved = hypot(value.translation.width, value.translation.height)
                if !isScrubbing && moved > Self.dragActivationDistance {
                    isScrubbing = true
                }
            }
            .onEnded { value in
                activePressToken = nil
                selection = tag(forX: value.location.x)
                isScrubbing = false
            }
    }

    private func tag(forX x: CGFloat) -> Tag {
        guard pillWidth > 0, !items.isEmpty else { return selection }
        let slotWidth = pillWidth / CGFloat(items.count)
        let clampedX = min(max(x, 0), pillWidth - 0.001)
        let index = min(max(Int(clampedX / slotWidth), 0), items.count - 1)
        return items[index].tag
    }
}
