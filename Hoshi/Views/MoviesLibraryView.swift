//
//  MoviesLibraryView.swift
//  Hoshi
//

import SwiftUI

struct MoviesLibraryView: View {
    var body: some View {
        NavigationStack {
            ZStack {
                AppTheme.background.ignoresSafeArea()

                ContentUnavailableCompat(
                    systemImage: "film.stack",
                    title: "La tua libreria è vuota",
                    message: "I film e le serie TV che salvi dai moduli esterni compariranno qui."
                )
            }
            .navigationTitle("Film e Serie TV")
            .hoshiLeadingPlaceholderButton()
        }
        .tint(.white)
    }
}

#Preview {
    MoviesLibraryView()
}
