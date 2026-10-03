//
//  MangaComicsRootView.swift
//  Hoshi
//
//  The Manga/Comics section's own tab bar — mirrors ContentView.swift's
//  structure exactly, just for this separate section. Reached from the
//  Anime/Film section's top-left toolbar button (see AppMode.swift).
//

import SwiftUI

struct MangaComicsRootView: View {
    private enum MangaTab: Hashable {
        case discover
        case manga
        case comics
    }

    @State private var selectedTab: MangaTab = .discover
    @State private var showingAccount = false

    var body: some View {
        TabView(selection: $selectedTab) {
            MangaDiscoverView()
                .toolbar(.hidden, for: .tabBar)
                .tag(MangaTab.discover)

            MangaLibraryView()
                .toolbar(.hidden, for: .tabBar)
                .tag(MangaTab.manga)

            ComicsLibraryView()
                .toolbar(.hidden, for: .tabBar)
                .tag(MangaTab.comics)
        }
        .safeAreaInset(edge: .bottom) {
            CustomTabBar(
                items: [
                    CustomTabBarItem(icon: "magnifyingglass", title: "Scopri", tag: MangaTab.discover),
                    CustomTabBarItem(icon: "book.closed", title: "Manga", tag: MangaTab.manga),
                    CustomTabBarItem(icon: "text.book.closed", title: "Comics", tag: MangaTab.comics)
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
    MangaComicsRootView()
}
