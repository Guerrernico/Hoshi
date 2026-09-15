//
//  MangaComicsRootView.swift
//  Hoshi
//
//  The Manga/Comics section's own tab bar — mirrors ContentView.swift's
//  structure exactly, just for this separate section. Reached from the
//  Anime/Film section's top-left toolbar button (see AppMode.swift).
//

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct MangaComicsRootView: View {
    private enum MangaTab: Hashable {
        case discover
        case manga
        case comics
    }

    @State private var selectedTab: MangaTab = .discover

    var body: some View {
        ZStack(alignment: .top) {
            TabView(selection: $selectedTab) {
                MangaDiscoverView()
                    .tabItem {
                        Image(systemName: "magnifyingglass")
                        Text("Scopri")
                    }
                    .tag(MangaTab.discover)

                MangaLibraryView()
                    .tabItem {
                        Image(systemName: "book.closed")
                        Text("Manga")
                    }
                    .tag(MangaTab.manga)

                ComicsLibraryView()
                    .tabItem {
                        Image(systemName: "text.book.closed")
                        Text("Comics")
                    }
                    .tag(MangaTab.comics)
            }
            .tint(.white)

            // TEMPORARY — geometry readout to track down the black-bars-
            // after-rotation report. Remove once that's confirmed fixed.
            orientationDebugOverlay
        }
    }

    private var orientationDebugOverlay: some View {
        GeometryReader { proxy in
            Text(debugText(geo: proxy.size))
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.green)
                .padding(6)
                .background(Color.black.opacity(0.75))
                .frame(maxWidth: .infinity, alignment: .leading)
                .allowsHitTesting(false)
        }
        .frame(height: 90)
    }

    private func debugText(geo: CGSize) -> String {
#if canImport(UIKit)
        let screen = UIScreen.main.bounds
        let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
        let window = scene?.windows.first
        let winFrame = window?.frame ?? .zero
        let winBounds = window?.bounds ?? .zero
        let orientation = scene?.interfaceOrientation.isLandscape == true ? "landscape" : "portrait"
        return """
        geo: \(Int(geo.width))x\(Int(geo.height))
        screen.bounds: \(Int(screen.width))x\(Int(screen.height))
        window.frame: \(Int(winFrame.width))x\(Int(winFrame.height))
        window.bounds: \(Int(winBounds.width))x\(Int(winBounds.height))
        orientation: \(orientation)
        """
#else
        return "geo: \(Int(geo.width))x\(Int(geo.height))"
#endif
    }
}

#Preview {
    MangaComicsRootView()
}
