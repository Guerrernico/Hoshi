//
//  MangaLibraryView.swift
//  Hoshi
//
//  "Manga" tab of the Manga/Comics section — placeholder for now.
//

import SwiftUI

struct MangaLibraryView: View {
    var body: some View {
        NavigationStack {
            ZStack {
                HoshiBackground()

                ContentUnavailableCompat(
                    systemImage: "book.closed",
                    title: "La tua libreria manga è vuota",
                    message: "I manga che leggi compariranno qui."
                )
            }
            .navigationTitle("Manga")
            .hoshiSwitchToAnimeButton()
        }
        .tint(.white)
    }
}

#Preview {
    MangaLibraryView()
}
