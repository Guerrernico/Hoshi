//
//  RootView.swift
//  Hoshi
//
//  Top-level switch between Hoshi's two sections — see AppMode.swift. The
//  switch itself plays the circular-wave transition ported from Eclipse-main
//  (see Views/AppModeSwitchTransition.swift): MangaComicsRootView always
//  carries the animated wipe, ContentView always stays static underneath,
//  which is what makes the same transition pair read correctly in both
//  switch directions.
//

import SwiftUI

struct RootView: View {
    @StateObject private var appMode = AppModeManager.shared

    var body: some View {
        ZStack {
            if appMode.section == .mangaAndComics {
                MangaComicsRootView()
                    .transition(.hoshiModeWave(origin: appMode.switchOrigin))
                    .zIndex(1)
            } else {
                ContentView()
                    .transition(.hoshiModeStatic)
                    .zIndex(0)
            }

            if let burst = appMode.activeBurst {
                AppModeSwitchBurstOverlay(burst: burst)
                    .id(burst.id)
                    .allowsHitTesting(false)
                    .zIndex(2)
            }
        }
        .coordinateSpace(name: AppModeManager.transitionCoordinateSpace)
    }
}

#Preview {
    RootView()
}
