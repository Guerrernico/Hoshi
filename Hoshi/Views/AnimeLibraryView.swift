//
//  AnimeLibraryView.swift
//  Hoshi
//

import SwiftUI

struct AnimeLibraryView: View {
    var body: some View {
        NavigationStack {
            ZStack {
                AppTheme.background.ignoresSafeArea()

                ContentUnavailableCompat(
                    systemImage: "sparkles",
                    title: "La tua libreria anime è vuota",
                    message: "Gli anime che salvi dai moduli esterni compariranno qui."
                )
            }
            .navigationTitle("Anime")
        }
        .tint(.white)
    }
}

#Preview {
    AnimeLibraryView()
}
