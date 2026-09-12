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

extension View {
    /// Top-left button shown on every tab (Scopri, Anime, Film e Serie TV).
    /// Wire up its action once the feature behind it exists.
    func hoshiLeadingPlaceholderButton() -> some View {
        toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                PlaceholderIconButton(systemImage: "person.crop.circle", accessibilityLabel: "Profilo")
            }
        }
    }
}
