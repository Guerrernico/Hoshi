//
//  HoshiApp.swift
//  Hoshi
//

import SwiftUI

@main
struct HoshiApp: App {
    /// Answers `supportedInterfaceOrientationsFor:` from `OrientationLock.shared`
    /// so HoshiVideoPlayerView can force landscape while it's on screen (see
    /// Hoshi/Player/OrientationLock.swift), reverting to Hoshi's normal
    /// orientation set everywhere else.
    @UIApplicationDelegateAdaptor(HoshiAppDelegate.self) private var appDelegate

    init() {
        AppTheme.configureTabBarAppearance()
        AppTheme.configurePageControlAppearance()
        TMDBService.configureSharedImageCache()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
        }
    }
}
