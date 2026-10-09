//
//  ContentView.swift
//  Hoshi
//
//  Uses Apple's own native tab bar (TabView + Tab) instead of a hand-built
//  one, so the floating glass capsule — material, blur, selection morph,
//  everything — is exactly what system apps get on iOS 26+, not a
//  hand-approximated copy of it (see git history for the hand-built
//  CustomTabBar this replaces, and the trouble getting its glass right).
//  Account is a `Tab(role: .search)`, which iOS 26 automatically pulls out
//  into its own separate floating circle next to the main capsule —
//  precisely the LunaNew/Eclipse look this was always modeled on, now from
//  the real API instead of reimplemented by hand. Its content is
//  AccountView directly, as this tab's own content, not a sheet — a native
//  Tab always switches content rather than presenting something transient,
//  so there's no "close" button on it anymore; leaving it is just tapping
//  another tab.
//
//  .tabBarMinimizeBehavior(.never) turns off the bar's default
//  shrink-on-scroll — Hoshi wants it always fully visible, never collapsing.
//
//  Below iOS 26 there's no Tab/role API at all, so `modernTabView` only
//  exists on 26+; older iOS falls back to `legacyTabView`, the classic
//  .tabItem-based TabView, which still looks and behaves like every other
//  app's bar on that OS version — never a broken or empty one, and no
//  change to Hoshi's iOS 16 minimum just for this.
//

import SwiftUI

struct ContentView: View {
    private enum AppTab: Hashable {
        case discover
        case anime
        case moviesAndShows
        case account
    }

    @State private var selectedTab: AppTab = .discover

    var body: some View {
        Group {
            if #available(iOS 26.0, *) {
                modernTabView
            } else {
                legacyTabView
            }
        }
        .tint(.white)
    }

    @available(iOS 26.0, *)
    private var modernTabView: some View {
        TabView(selection: $selectedTab) {
            Tab("Scopri", systemImage: "magnifyingglass", value: AppTab.discover) {
                DiscoverView()
            }
            Tab("Anime", systemImage: "sparkles", value: AppTab.anime) {
                AnimeLibraryView()
            }
            Tab("Film/TV", systemImage: "film.fill", value: AppTab.moviesAndShows) {
                MoviesLibraryView()
            }
            Tab("Account", systemImage: "person.crop.circle", value: AppTab.account, role: .search) {
                AccountView()
            }
        }
        .tabBarMinimizeBehavior(.never)
    }

    private var legacyTabView: some View {
        TabView(selection: $selectedTab) {
            DiscoverView()
                .tabItem { Label("Scopri", systemImage: "magnifyingglass") }
                .tag(AppTab.discover)

            AnimeLibraryView()
                .tabItem { Label("Anime", systemImage: "sparkles") }
                .tag(AppTab.anime)

            MoviesLibraryView()
                .tabItem { Label("Film/TV", systemImage: "film.fill") }
                .tag(AppTab.moviesAndShows)

            AccountView()
                .tabItem { Label("Account", systemImage: "person.crop.circle") }
                .tag(AppTab.account)
        }
    }
}

#Preview {
    ContentView()
}
