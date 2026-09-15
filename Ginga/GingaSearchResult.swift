//
//  GingaSearchResult.swift
//  Hoshi
//
//  Common shape MangaDiscoverView's results grid renders, whichever source
//  (AniList for manga, Comic Vine for fumetti) a given result came from —
//  plays the same role MediaCardItem plays for Hoshi's own TMDB-backed search.
//

import Foundation

enum GingaSearchKind {
    case manga
    case comic
}

struct GingaSearchResult: Identifiable {
    let id: String
    let kind: GingaSearchKind
    let title: String
    let imageURL: URL?
    let subtitle: String?

    init(manga: AniListMedia) {
        id = "manga_\(manga.id)"
        kind = .manga
        title = manga.displayTitle
        imageURL = (manga.coverImage.large ?? manga.coverImage.medium).flatMap(URL.init(string:))
        if let chapters = manga.chapters, chapters > 0 {
            subtitle = "\(chapters) capitoli"
        } else {
            subtitle = manga.friendlyStatus
        }
    }

    init(comic: ComicVineVolume) {
        id = "comic_\(comic.id)"
        kind = .comic
        title = comic.name
        imageURL = comic.image?.mediumUrl.flatMap(URL.init(string:))
        if let publisher = comic.publisher?.name, let year = comic.startYear {
            subtitle = "\(publisher) · \(year)"
        } else {
            subtitle = comic.publisher?.name ?? comic.startYear
        }
    }
}
