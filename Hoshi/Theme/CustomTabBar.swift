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
//  Selecting a tab is a press-and-drag "scrub", modeled after a reference
//  screenshot the user supplied of another app's bar: the small pill that
//  normally marks the current tab inline, in the bar itself, disappears
//  from the bar the moment you hold it and reappears as a single enlarged
//  badge floating above the bar, centered over whichever tab is under the
//  finger — not a magnifying lens revealing several icons through a window,
//  just the one current/previewed tab's own icon+label, bigger. Dragging
//  slides that badge between tabs without touching the real selection at
//  all; only releasing commits whatever's under it as the new selection,
//  at which point the badge goes away and the bar's own inline pill
//  reappears at the new tab. A quick tap (released before the hold delay,
//  without much movement) still switches immediately.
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
    private static var holdToScrubDelay: UInt64 { 280_000_000 }
    private static var dragActivationDistance: CGFloat { 16 }
    private static var badgeDiameter: CGFloat { 72 }
    /// How far above the bar's top edge the floating badge's center sits.
    private static var badgeLift: CGFloat { 50 }

    @State private var pillWidth: CGFloat = 0
    @State private var isScrubbing = false
    @State private var scrubTag: Tag?
    @State private var latestDragX: CGFloat = 0
    @State private var activePressToken: UUID?

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    tabLabel(for: item, highlighted: !isScrubbing && item.tag == selection)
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
            .animation(.spring(response: 0.3, dampingFraction: 0.75), value: isScrubbing)
            .animation(.spring(response: 0.35, dampingFraction: 0.8), value: selection)
            .glassChrome(Capsule(), enabled: true, off: Material.ultraThinMaterial)
            .overlay(alignment: .topLeading) {
                if isScrubbing, pillWidth > 0, let previewItem = items.first(where: { $0.tag == scrubTag }) {
                    previewBadge(for: previewItem)
                        .position(x: clampedBadgeX, y: -Self.badgeLift)
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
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

    private func tabLabel(for item: CustomTabBarItem<Tag>, highlighted: Bool) -> some View {
        VStack(spacing: 4) {
            Image(systemName: item.icon)
                .font(.system(size: 20))
            Text(item.title)
                .font(.system(size: 10, weight: .medium))
        }
        .foregroundStyle(highlighted ? .white : .white.opacity(0.5))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if highlighted {
                Capsule()
                    .fill(Color.white.opacity(0.16))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
            }
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(item.title)
    }

    /// The single enlarged badge that floats above the bar while scrubbing,
    /// showing just the one tab currently under the finger — not a lens
    /// revealing the row underneath it.
    private func previewBadge(for item: CustomTabBarItem<Tag>) -> some View {
        VStack(spacing: 2) {
            Image(systemName: item.icon)
                .font(.system(size: 28))
            Text(item.title)
                .font(.system(size: 11, weight: .semibold))
        }
        .foregroundStyle(.white)
        .frame(width: Self.badgeDiameter, height: Self.badgeDiameter)
        .background(.ultraThinMaterial, in: Circle())
        .overlay(Circle().stroke(Color.white.opacity(0.35), lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
    }

    private var clampedBadgeX: CGFloat {
        min(max(latestDragX, Self.badgeDiameter / 2), pillWidth - Self.badgeDiameter / 2)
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
                        beginScrubbing(at: latestDragX)
                    }
                }

                // Moving far enough before the hold delay elapses also
                // enters scrub mode right away, so a deliberate drag doesn't
                // have to wait out the hold timer first.
                let moved = hypot(value.translation.width, value.translation.height)
                if !isScrubbing && moved > Self.dragActivationDistance {
                    beginScrubbing(at: value.location.x)
                }

                if isScrubbing {
                    scrubTag = tag(forX: value.location.x)
                }
            }
            .onEnded { value in
                activePressToken = nil
                selection = tag(forX: value.location.x)
                isScrubbing = false
                scrubTag = nil
            }
    }

    private func beginScrubbing(at x: CGFloat) {
        isScrubbing = true
        scrubTag = tag(forX: x)
    }

    private func tag(forX x: CGFloat) -> Tag {
        guard pillWidth > 0, !items.isEmpty else { return selection }
        let slotWidth = pillWidth / CGFloat(items.count)
        let clampedX = min(max(x, 0), pillWidth - 0.001)
        let index = min(max(Int(clampedX / slotWidth), 0), items.count - 1)
        return items[index].tag
    }
}
