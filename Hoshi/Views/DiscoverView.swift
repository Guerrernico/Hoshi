//
//  DiscoverView.swift
//  Hoshi
//

import SwiftUI

struct DiscoverView: View {
    @State private var searchText = ""

    var body: some View {
        NavigationStack {
            ZStack {
                AppTheme.background.ignoresSafeArea()

                if searchText.isEmpty {
                    ContentUnavailableCompat(
                        systemImage: "magnifyingglass",
                        title: "Scopri anime, film e serie TV",
                        message: "Cerca un titolo per iniziare. I risultati arriveranno dai moduli esterni che installerai."
                    )
                } else {
                    ContentUnavailableCompat(
                        systemImage: "sparkle.magnifyingglass",
                        title: "Nessun risultato",
                        message: "Nessun modulo esterno è ancora configurato per cercare \"\(searchText)\"."
                    )
                }
            }
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "Cerca anime, film o serie TV")
            .hoshiLeadingPlaceholderButton()
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    PlaceholderIconButton(systemImage: "line.3.horizontal.decrease.circle", accessibilityLabel: "Filtri")
                }
            }
        }
        .tint(.white)
    }
}

#Preview {
    DiscoverView()
}
