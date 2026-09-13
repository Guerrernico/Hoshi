//
//  AppMode.swift
//  Hoshi
//
//  Hoshi has two completely separate sections — Anime/Film (streaming, via
//  external modules) and Manga/Comics (reading) — switched between via the
//  toolbar button that used to be an inert "Profilo" placeholder. This is
//  the shared piece of state RootView and both buttons (one in each
//  section, pointing at the other) read/write.
//

import Foundation

enum AppSection {
    case animeAndMovies
    case mangaAndComics
}

@MainActor
final class AppModeManager: ObservableObject {
    static let shared = AppModeManager()

    @Published var section: AppSection = .animeAndMovies

    private init() {}
}
