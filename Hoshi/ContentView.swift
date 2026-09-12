//
//  ContentView.swift
//  Hoshi
//

import SwiftUI

struct ContentView: View {
    private enum AppTab: Hashable {
        case discover
        case anime
        case moviesAndShows
    }

    @State private var selectedTab: AppTab = .discover

    var body: some View {
        TabView(selection: $selectedTab) {
            DiscoverView()
                .tabItem {
                    Image(systemName: "magnifyingglass")
                    Text("Scopri")
                }
                .tag(AppTab.discover)

            AnimeLibraryView()
                .tabItem {
                    Image(systemName: "sparkles")
                    Text("Anime")
                }
                .tag(AppTab.anime)

            MoviesLibraryView()
                .tabItem {
                    Image(systemName: "film.fill")
                    Text("Film e Serie TV")
                }
                .tag(AppTab.moviesAndShows)
        }
        .tint(.white)
    }
}

#Preview {
    ContentView()
}
