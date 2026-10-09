//
//  MangaComicsRootView.swift
//  Hoshi
//
//  The Manga/Comics section's own tab bar — mirrors ContentView.swift's
//  structure exactly, just for this separate section (same reasoning there
//  for everything below). Reached from the Anime/Film section's top-left
//  toolbar button (see AppMode.swift).
//

import SwiftUI

struct MangaComicsRootView: View {
    private enum MangaTab: Hashable {
        case discover
        case manga
        case comics
        case account
    }

    @State private var selectedTab: MangaTab = .discover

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
            Tab("Scopri", systemImage: "magnifyingglass", value: MangaTab.discover) {
                MangaDiscoverView()
            }
            Tab("Manga", systemImage: "book.closed", value: MangaTab.manga) {
                MangaLibraryView()
            }
            Tab("Comics", systemImage: "text.book.closed", value: MangaTab.comics) {
                ComicsLibraryView()
            }
            Tab("Account", systemImage: "person.crop.circle", value: MangaTab.account, role: .search) {
                AccountView()
            }
        }
        .tabBarMinimizeBehavior(.never)
    }

    private var legacyTabView: some View {
        TabView(selection: $selectedTab) {
            MangaDiscoverView()
                .tabItem { Label("Scopri", systemImage: "magnifyingglass") }
                .tag(MangaTab.discover)

            MangaLibraryView()
                .tabItem { Label("Manga", systemImage: "book.closed") }
                .tag(MangaTab.manga)

            ComicsLibraryView()
                .tabItem { Label("Comics", systemImage: "text.book.closed") }
                .tag(MangaTab.comics)

            AccountView()
                .tabItem { Label("Account", systemImage: "person.crop.circle") }
                .tag(MangaTab.account)
        }
    }
}

#Preview {
    MangaComicsRootView()
}
