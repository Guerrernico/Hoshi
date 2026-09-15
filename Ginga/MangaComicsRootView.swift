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

    var body: some View {
        TabView(selection: $selectedTab) {
            MangaDiscoverView()
                .tabItem {
                    Image(systemName: "magnifyingglass")
                    Text("Scopri")
                }
                .tag(MangaTab.discover)

            MangaLibraryView()
                .tabItem {
                    Image(systemName: "book.closed")
                    Text("Manga")
                }
                .tag(MangaTab.manga)

            ComicsLibraryView()
                .tabItem {
                    Image(systemName: "text.book.closed")
                    Text("Comics")
                }
                .tag(MangaTab.comics)
        }
        .tint(.white)
    }
}

#Preview {
    MangaComicsRootView()
}
