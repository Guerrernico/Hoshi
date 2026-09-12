//
//  HoshiApp.swift
//  Hoshi
//

import SwiftUI

@main
struct HoshiApp: App {
    init() {
        AppTheme.configureTabBarAppearance()
        AppTheme.configurePageControlAppearance()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(.dark)
        }
    }
}
