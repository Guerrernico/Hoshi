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
//  Background is plain `.ultraThinMaterial` — no extra black tint on top,
//  unlike .hoshiFrostedBackground() on the app's info cards. The floating
//  bar is meant to read as simply translucent/"opacized" over whatever's
//  behind it (closer to LunaNew's own reference look) rather than as a
//  darker tinted panel.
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

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    tabButton(for: item)
                }
            }
            .frame(height: Self.barHeight)
            .background(.ultraThinMaterial)
            .clipShape(Capsule())

            Button(action: onExtraButtonTap) {
                Image(systemName: extraButtonIcon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: Self.barHeight, height: Self.barHeight)
                    .background(.ultraThinMaterial)
                    .clipShape(Circle())
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func tabButton(for item: CustomTabBarItem<Tag>) -> some View {
        let isSelected = item.tag == selection
        return Button {
            selection = item.tag
        } label: {
            VStack(spacing: 4) {
                Image(systemName: item.icon)
                    .font(.system(size: 20))
                Text(item.title)
                    .font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(isSelected ? .white : .white.opacity(0.5))
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }
}
