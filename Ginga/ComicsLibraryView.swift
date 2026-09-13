//
//  ComicsLibraryView.swift
//  Hoshi
//
//  "Comics" tab of the Manga/Comics section — placeholder for now.
//

import SwiftUI

struct ComicsLibraryView: View {
    var body: some View {
        NavigationStack {
            ZStack {
                HoshiBackground()

                ContentUnavailableCompat(
                    systemImage: "text.book.closed",
                    title: "La tua libreria fumetti è vuota",
                    message: "I fumetti che leggi compariranno qui."
                )
            }
            .navigationTitle("Comics")
            .hoshiSwitchToAnimeButton()
        }
        .tint(.white)
    }
}

#Preview {
    ComicsLibraryView()
}
