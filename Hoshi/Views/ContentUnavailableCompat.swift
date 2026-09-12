//
//  ContentUnavailableCompat.swift
//  Hoshi
//

import SwiftUI

/// A small placeholder view used by the empty states across the app.
/// Kept as a plain SwiftUI view (instead of `ContentUnavailableView`) so the
/// UI stays consistent even on OS versions where that API isn't available.
struct ContentUnavailableCompat: View {
    let systemImage: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 44, weight: .medium))
                .foregroundStyle(.gray)

            Text(title)
                .font(.headline)
                .foregroundStyle(.white)

            Text(message)
                .font(.subheadline)
                .foregroundStyle(.gray)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
    }
}
