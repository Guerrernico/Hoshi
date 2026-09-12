//
//  PlaceholderToolbarButtons.swift
//  Hoshi
//

import SwiftUI

/// A generic icon button used for the not-yet-wired-up toolbar actions.
struct PlaceholderIconButton: View {
    let systemImage: String
    let accessibilityLabel: String
    var action: () -> Void = {}

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .foregroundStyle(.white)
        }
        .accessibilityLabel(accessibilityLabel)
    }
}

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

extension View {
    /// Top-left button shown on every tab (Scopri, Anime, Film e Serie TV).
    /// It naturally disappears wherever a screen hides its own navigation
    /// bar — MediaDetailView and the video player both do — since it's the
    /// same toolbar being hidden. Wire up its action once the feature
    /// behind it exists.
    func hoshiLeadingPlaceholderButton() -> some View {
        toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                PlaceholderIconButton(systemImage: "person.crop.circle", accessibilityLabel: "Profilo")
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
