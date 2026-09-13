//
//  RootView.swift
//  Hoshi
//
//  Top-level switch between Hoshi's two sections — see AppMode.swift.
//

import SwiftUI

struct RootView: View {
    @StateObject private var appMode = AppModeManager.shared

    var body: some View {
        switch appMode.section {
        case .animeAndMovies:
            ContentView()
        case .mangaAndComics:
            MangaComicsRootView()
        }
    }
}

#Preview {
    RootView()
}
