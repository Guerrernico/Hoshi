//
//  PlaceholderToolbarButtons.swift
//  Hoshi
//

import SwiftUI

/// Top-right button shown on every tab (Scopri, Anime, Film e Serie TV).
/// Opens module management — the only place in the app to install/activate
/// the modules the playback picker sheet searches.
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
    func hoshiModulesToolbarButton() -> some View {
        toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                ModulesToolbarButton()
            }
        }
    }
}
