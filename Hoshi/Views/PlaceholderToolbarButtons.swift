//
//  PlaceholderToolbarButtons.swift
//  Hoshi
//

import SwiftUI

/// Top-right button shown only on Scopri. Opens module management — the
/// only place in the app to install/activate the modules the playback
/// picker sheet searches.
private struct ModulesToolbarButton: View {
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
            ModulesManagementView()
        }
    }
}

/// Top-left button on every tab, in both sections — switches AppMode's
/// section to whichever one this instance points at. It naturally
/// disappears wherever a screen hides its own navigation bar (MediaDetailView,
/// the video player), since it's the same toolbar being hidden.
private struct AppSectionSwitchButton: View {
    @ObservedObject private var appMode = AppModeManager.shared
    let systemImage: String
    let targetSection: AppSection
    let accessibilityLabel: String

    var body: some View {
        Button {
            appMode.section = targetSection
        } label: {
            Image(systemName: systemImage)
                .foregroundStyle(.white)
        }
        .accessibilityLabel(accessibilityLabel)
    }
}

extension View {
    /// Shown on every Anime/Film tab (Scopri, Anime, Film e Serie TV) —
    /// switches to the Manga/Comics section.
    func hoshiSwitchToMangaButton() -> some View {
        toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                AppSectionSwitchButton(systemImage: "book.closed", targetSection: .mangaAndComics, accessibilityLabel: "Manga e Fumetti")
            }
        }
    }

    /// Shown on every Manga/Comics tab (Scopri, Manga, Comics) — switches
    /// back to the Anime/Film section.
    func hoshiSwitchToAnimeButton() -> some View {
        toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                AppSectionSwitchButton(systemImage: "film", targetSection: .animeAndMovies, accessibilityLabel: "Anime e Film")
            }
        }
    }

    /// Top-right button shown only on Scopri.
    func hoshiModulesToolbarButton() -> some View {
        toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                ModulesToolbarButton()
            }
        }
    }
}
