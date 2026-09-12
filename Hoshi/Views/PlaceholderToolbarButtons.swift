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

/// Top-left button shown on every tab (Scopri, Anime, Film e Serie TV).
/// Used to be an inert placeholder ("Profilo") — now opens module management,
/// since that's the only place in the app to install/activate the modules
/// the playback picker sheet searches.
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
    func hoshiLeadingPlaceholderButton() -> some View {
        toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                ModulesToolbarButton()
            }
        }
    }
}
