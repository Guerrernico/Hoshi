//
//  DownloadedEpisodesView.swift
//  Hoshi
//
//  Reached from a top-right button on each library screen. A separate page
//  rather than a popup sheet — downloaded content is meant to stick around
//  and be browsed/managed (delete an episode, tap to play it), which fits a
//  real navigable screen much better than a quick modal.
//
//  This is the navigation shell and empty state only: Hoshi has no download
//  manager yet (nothing writes a stream to disk, tracks progress, or lists
//  what's saved), so there's nothing to list here until that's built.
//

import SwiftUI

struct DownloadedEpisodesView: View {
    enum Kind {
        case anime
        case moviesAndShows

        var title: String {
            switch self {
            case .anime: return "Episodi scaricati"
            case .moviesAndShows: return "Episodi scaricati"
            }
        }

        var emptyMessage: String {
            switch self {
            case .anime: return "Gli episodi anime che scarichi compariranno qui."
            case .moviesAndShows: return "Gli episodi di film e serie TV che scarichi compariranno qui."
            }
        }
    }

    let kind: Kind

    var body: some View {
        ZStack {
            HoshiBackground()

            ContentUnavailableCompat(
                systemImage: "arrow.down.circle",
                title: "Nessun episodio scaricato",
                message: kind.emptyMessage
            )
        }
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
    }
}

#Preview {
    NavigationStack {
        DownloadedEpisodesView(kind: .anime)
    }
}
