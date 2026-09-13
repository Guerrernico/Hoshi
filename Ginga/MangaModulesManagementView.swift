//
//  MangaModulesManagementView.swift
//  Hoshi
//
//  Module management for the Manga/Comics section — reached from a
//  top-right button on its "Scopri" tab, same placement convention as the
//  Anime/Film section's own modules button.
//
//  Manga/comics modules will be a different shape from the video ones
//  (ServiceManager/JSController in Hoshi/Modules), so this doesn't reuse
//  that engine — for now this is just the navigation shell and an empty
//  state, nothing else, as asked.
//

import SwiftUI

struct MangaModulesManagementView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                HoshiBackground()

                ContentUnavailableCompat(
                    systemImage: "square.stack.3d.up",
                    title: "Nessun modulo installato",
                    message: "I moduli per manga e fumetti compariranno qui."
                )
            }
            .navigationTitle("Moduli")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Chiudi") { dismiss() }
                        .foregroundStyle(.white)
                }
            }
        }
        .tint(.white)
    }
}

private struct MangaModulesToolbarButton: View {
    @State private var showingModules = false

    var body: some View {
        Button {
            showingModules = true
        } label: {
            Image(systemName: "square.stack.3d.up")
                .foregroundStyle(.white)
        }
        .accessibilityLabel("Moduli")
        .sheet(isPresented: $showingModules) {
            MangaModulesManagementView()
        }
    }
}

extension View {
    /// Top-right button shown only on the Manga/Comics section's Scopri tab.
    func hoshiMangaModulesToolbarButton() -> some View {
        toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                MangaModulesToolbarButton()
            }
        }
    }
}

#Preview {
    MangaModulesManagementView()
}
