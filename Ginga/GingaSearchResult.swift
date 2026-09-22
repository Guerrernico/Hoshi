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
    /// AniList's or Comic Vine's own numeric id, whichever `kind` says this
    /// is — so tapping a result can open GingaDetailView(itemId:...:kind:).
    /// Kept separate from `id` (a prefixed string) since that one only
    /// needs to be unique for ForEach/Identifiable, not usable as either
    /// source's own id.
    let contentId: Int
    let statusText: String?

    init(manga: AniListMedia) {
        id = "manga_\(manga.id)"
        kind = .manga
        title = manga.displayTitle
        imageURL = (manga.coverImage.large ?? manga.coverImage.medium).flatMap(URL.init(string:))
        contentId = manga.id
        statusText = manga.friendlyStatus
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
        contentId = comic.id
        statusText = nil
        if let publisher = comic.publisher?.name, let year = comic.startYear {
            subtitle = "\(publisher) · \(year)"
        } else {
            subtitle = comic.publisher?.name ?? comic.startYear
        }
    }

    /// MangaDiscoverView's "Continua a leggere" row — built straight from
    /// the bookmark's own title/cover/kind snapshot (see GingaBookmark),
    /// not a fresh AniList/Comic Vine lookup by id.
    init(bookmark: GingaBookmark) {
        id = "bookmark_\(bookmark.itemId)_\(bookmark.kind.rawValue)"
        kind = bookmark.kind == .manga ? .manga : .comic
        title = bookmark.title
        imageURL = bookmark.coverURL.flatMap(URL.init(string:))
        contentId = bookmark.itemId
        statusText = nil
        subtitle = "\(bookmark.kind == .manga ? "Capitolo" : "Numero") \(gingaFormattedChapterNumber(bookmark.chapterNumber))"
    }

    /// ComicVineService's "recently updated" row — one entry per volume
    /// (series), built from its single most recently released issue rather
    /// than a fresh volume search, since Comic Vine has no "recently
    /// updated volume" concept of its own to sort by (see
    /// ComicVineService.recentlyUpdatedComics).
    init(recentIssue issue: ComicVineIssueSummary, volume: ComicVineVolumeRef) {
        id = "recent_comic_\(volume.id)"
        kind = .comic
        title = volume.name ?? "Sconosciuto"
        imageURL = issue.image?.mediumUrl.flatMap(URL.init(string:))
        contentId = volume.id
        statusText = nil
        if let issueNumber = issue.issueNumber {
            subtitle = "Numero \(issueNumber)"
        } else {
            subtitle = issue.name
        }
    }
}

/// Shared with MangaReaderView/GingaDetailView's own formattedNumber
/// (kept private there) — trims a whole-number chapter's trailing ".0"
/// ("Capitolo 12" rather than "Capitolo 12.0") without touching a
/// fractional one ("Capitolo 12.5").
private func gingaFormattedChapterNumber(_ number: Double) -> String {
    number.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(number)) : String(number)
}
