//
//  AnimeLibraryView.swift
//  Hoshi
//

import SwiftUI

struct AnimeLibraryView: View {
    var body: some View {
        NavigationStack {
            ZStack {
                HoshiBackground()

                ContentUnavailableCompat(
                    systemImage: "sparkles",
                    title: "La tua libreria anime è vuota",
                    message: "Gli anime che salvi dai moduli esterni compariranno qui."
                )
            }
            .navigationTitle("Anime")
            .hoshiLeadingPlaceholderButton()
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    NavigationLink {
                        DownloadedEpisodesView(kind: .anime)
                    } label: {
                        Image(systemName: "arrow.down.circle")
                            .foregroundStyle(.white)
                    }
                    .accessibilityLabel("Episodi scaricati")
                }
            }
        }
        .tint(.white)
    }
}

#Preview {
    AnimeLibraryView()
}
