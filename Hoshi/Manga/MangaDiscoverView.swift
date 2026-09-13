//
//  MangaDiscoverView.swift
//  Hoshi
//
//  "Scopri" tab of the Manga/Comics section — placeholder for now, same as
//  the rest of this section: only the navigation shell (tab bar + the
//  button back to Anime/Film) is built so far.
//

import SwiftUI

struct MangaDiscoverView: View {
    var body: some View {
        NavigationStack {
            ZStack {
                HoshiBackground()

                ContentUnavailableCompat(
                    systemImage: "magnifyingglass",
                    title: "Scopri manga e fumetti",
                    message: "Qui potrai presto scoprire manga e fumetti."
                )
            }
            .navigationTitle("Scopri")
            .hoshiSwitchToAnimeButton()
            .hoshiMangaModulesToolbarButton()
        }
        .tint(.white)
    }
}

#Preview {
    MangaDiscoverView()
}
