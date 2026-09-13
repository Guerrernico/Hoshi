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
/// section to whichever one this instance points at, playing the circular
/// wave transition (see AppModeSwitchTransition.swift) radiating from this
/// button's own position. It naturally disappears wherever a screen hides
/// its own navigation bar (MediaDetailView, the video player), since it's
/// the same toolbar being hidden.
private struct AppSectionSwitchButton: View {
    @ObservedObject private var appMode = AppModeManager.shared
    let systemImage: String
    let targetSection: AppSection
    let accessibilityLabel: String

    /// This button's own last-known frame, tracked locally rather than
    /// pushed straight into AppModeManager: the same button exists on every
    /// tab of a section, and every one of those tabs can stay mounted at
    /// once, so a shared property fed continuously by all of them would race
    /// (see the comment on AppModeManager.switchOrigin). Reading this local
    /// copy at tap time guarantees the origin used is this exact button's.
    @State private var frame: CGRect = .zero

    var body: some View {
        Button {
            let origin = frame == .zero ? nil : CGPoint(x: frame.midX, y: frame.midY)
            appMode.switchTo(targetSection, origin: origin)
        } label: {
            Image(systemName: systemImage)
                .foregroundStyle(.white)
                .background(
                    GeometryReader { proxy in
                        // `.global`, not a custom named space: this button lives
                        // inside a ToolbarItem, hosted by UIKit's navigation bar —
                        // a named coordinate space declared on RootView's body
                        // can't be resolved across that boundary. `.global` always
                        // resolves, everywhere.
                        Color.clear.preference(
                            key: AppModeSwitchOriginPreferenceKey.self,
                            value: proxy.frame(in: .global)
                        )
                    }
                )
        }
        .accessibilityLabel(accessibilityLabel)
        .onPreferenceChange(AppModeSwitchOriginPreferenceKey.self) { frame = $0 }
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
