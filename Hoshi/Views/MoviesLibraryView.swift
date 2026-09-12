//
//  MoviesLibraryView.swift
//  Hoshi
//

import SwiftUI

struct MoviesLibraryView: View {
    var body: some View {
        NavigationStack {
            ZStack {
                HoshiBackground()

                ContentUnavailableCompat(
                    systemImage: "film.stack",
                    title: "La tua libreria è vuota",
                    message: "I film e le serie TV che salvi dai moduli esterni compariranno qui."
                )
            }
            .navigationTitle("Film e Serie TV")
            .hoshiLeadingPlaceholderButton()
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    NavigationLink {
                        DownloadedEpisodesView(kind: .moviesAndShows)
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
    MoviesLibraryView()
}
