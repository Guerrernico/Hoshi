//
//  AppTheme.swift
//  Hoshi
//

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

enum AppTheme {
    /// Matches the dark, near-opaque tab bar background used across the Eclipse app family.
    static let background = Color(red: 0.06, green: 0.06, blue: 0.06)
    static let cardBackground = Color(red: 0.1, green: 0.1, blue: 0.1)

    static func configureTabBarAppearance() {
#if canImport(UIKit) && !os(watchOS)
        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = UIColor(red: 0.06, green: 0.06, blue: 0.06, alpha: 0.92)
        appearance.shadowColor = .clear

        let itemAppearance = UITabBarItemAppearance()
        itemAppearance.normal.iconColor = .gray
        itemAppearance.normal.titleTextAttributes = [.foregroundColor: UIColor.gray]
        itemAppearance.selected.iconColor = .white
        itemAppearance.selected.titleTextAttributes = [.foregroundColor: UIColor.white]

        appearance.stackedLayoutAppearance = itemAppearance
        appearance.inlineLayoutAppearance = itemAppearance
        appearance.compactInlineLayoutAppearance = itemAppearance

        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
#endif
    }
}
