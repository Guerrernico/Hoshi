//
//  ContentView.swift
//  Hoshi
//
//  The native tab bar chrome is hidden per-tab and replaced with
//  CustomTabBar (see Theme/CustomTabBar.swift for why) laid into its place
//  via .safeAreaInset(edge: .bottom) — TabView itself still owns tab
//  selection/content lifecycle, only its own bottom chrome is swapped out.
//

import SwiftUI

struct ContentView: View {
    private enum AppTab: Hashable {
        case discover
        case anime
        case moviesAndShows
    }

    @State private var selectedTab: AppTab = .discover
    @State private var showingAccount = false

    var body: some View {
        TabView(selection: $selectedTab) {
            DiscoverView()
                .toolbar(.hidden, for: .tabBar)
                .tag(AppTab.discover)

            AnimeLibraryView()
                .toolbar(.hidden, for: .tabBar)
                .tag(AppTab.anime)

            MoviesLibraryView()
                .toolbar(.hidden, for: .tabBar)
                .tag(AppTab.moviesAndShows)
        }
        .safeAreaInset(edge: .bottom) {
            CustomTabBar(
                items: [
                    CustomTabBarItem(icon: "magnifyingglass", title: "Scopri", tag: AppTab.discover),
                    CustomTabBarItem(icon: "sparkles", title: "Anime", tag: AppTab.anime),
                    CustomTabBarItem(icon: "film.fill", title: "Film e Serie TV", tag: AppTab.moviesAndShows)
                ],
                selection: $selectedTab,
                extraButtonIcon: "person.crop.circle",
                onExtraButtonTap: { showingAccount = true }
            )
        }
        .sheet(isPresented: $showingAccount) {
            AccountView()
        }
        .tint(.white)
    }
}

#Preview {
    ContentView()
}
