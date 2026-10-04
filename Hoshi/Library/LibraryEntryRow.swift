//
//  LibraryEntryRow.swift
//  Hoshi
//
//  The list row a library folder shows for one of its titles, styled after
//  Shirox's own library list row: cover on the left, then stacked to its
//  right the title (larger), a watched/total episode count line, a "next
//  episode" line (or a blank spacer when that's not knowable), and a row of
//  genre tags. The thin separator between rows is the plain List's own —
//  same technique Shirox uses, no custom Divider needed.
//

import SwiftUI

struct LibraryEntryRow: View {
    let item: LibraryItem

    @ObservedObject private var tierLists = TierListManager.shared
    @State private var genres: [String] = []
    @State private var totalEpisodes: Int?
    @State private var watchedEpisodes: Int = 0
    @State private var nextEpisodeText: String?
    @State private var isMovieWatched = false
    @State private var movieProgress: Double = 0

    private var posterURL: URL? {
        if let externalPoster = item.moduleSource?.posterURL {
            return URL(string: externalPoster)
        }
        return item.posterPath.flatMap { URL(string: "\(TMDBService.posterImageBaseURL)\($0)") }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AsyncImage(url: posterURL) { phase in
                if case .success(let image) = phase {
                    image.resizable().aspectRatio(contentMode: .fill)
                } else {
                    Rectangle()
                        .fill(Color.white.opacity(0.1))
                        .overlay(Image(systemName: item.isMovie ? "film" : "tv").foregroundStyle(.white.opacity(0.4)))
                }
            }
            .frame(width: 70, height: 105)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .shadow(color: .black.opacity(0.25), radius: 3, x: 0, y: 1)

            VStack(alignment: .leading, spacing: 5) {
                Text(item.displayTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)

                Text(progressLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let nextEpisodeText {
                    Text(nextEpisodeText)
                        .font(.caption2)
                        .foregroundStyle(HoshiPalette.uiAccent)
                } else {
                    Text(" ")
                        .font(.caption2)
                }

                if !genres.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(genres.prefix(3), id: \.self) { genre in
                            Text(genre)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.white.opacity(0.8))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.white.opacity(0.1), in: Capsule())
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: isInTierList ? "trophy.fill" : "trophy")
                .font(.caption)
                .foregroundStyle(isInTierList ? HoshiPalette.uiAccent : .white.opacity(0.25))
                .padding(.top, 2)
        }
        .padding(.vertical, 4)
        .task { await loadDetails() }
    }

    private var isInTierList: Bool {
        tierLists.isInAnyList(mediaId: item.id, isMovie: item.isMovie)
    }

    private var progressLine: String {
        if item.isMovie {
            if isMovieWatched { return "Guardato" }
            if movieProgress > 0.02 { return "In corso · \(Int(movieProgress * 100))%" }
            return "Da guardare"
        }
        if let totalEpisodes {
            return "\(watchedEpisodes)/\(totalEpisodes) episodi"
        }
        return "\(watchedEpisodes) episodi visti"
    }

    private func loadDetails() async {
        if let moduleSource = item.moduleSource {
            nextEpisodeText = "Salvato da \(moduleSource.sourceName)"
            if item.isMovie {
                isMovieWatched = ProgressManager.shared.isMovieWatched(movieId: item.id, title: item.title)
                movieProgress = ProgressManager.shared.getMovieProgress(movieId: item.id, title: item.title)
            } else {
                watchedEpisodes = ProgressManager.shared.watchedEpisodeCount(showId: item.id)
            }
            return
        }

        if item.isMovie {
            isMovieWatched = ProgressManager.shared.isMovieWatched(movieId: item.id, title: item.title)
            movieProgress = ProgressManager.shared.getMovieProgress(movieId: item.id, title: item.title)
            guard let detail = try? await TMDBService.shared.movieDetail(id: item.id) else { return }
            genres = detail.genres.map { $0.name }
        } else {
            watchedEpisodes = ProgressManager.shared.watchedEpisodeCount(showId: item.id)
            guard let detail = try? await TMDBService.shared.tvShowDetail(id: item.id) else { return }
            genres = detail.genres.map { $0.name }
            totalEpisodes = detail.numberOfEpisodes
            nextEpisodeText = Self.nextEpisodeLabel(from: detail.nextEpisodeToAir?.airDate)
        }
    }

    private static let tmdbDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter
    }()

    private static func nextEpisodeLabel(from airDateString: String?) -> String? {
        guard let airDateString, let airDate = tmdbDateFormatter.date(from: airDateString) else { return nil }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let target = calendar.startOfDay(for: airDate)
        let days = calendar.dateComponents([.day], from: today, to: target).day ?? 0
        if days < 0 { return nil }
        if days == 0 { return "Nuovo episodio oggi" }
        if days == 1 { return "Nuovo episodio domani" }
        return "Nuovo episodio tra \(days) giorni"
    }
}

/// The row a folder shows inside a list of titles — both a top-level
/// library's own folders (AnimeLibraryView/MoviesLibraryView) and a folder's
/// subfolders (LibraryFolderDetailView) — a fanned poster stack scaled to
/// match LibraryEntryRow's own row height exactly (posters here are the same
/// 70×105 size items use) so folder and title rows line up in the same list.
/// The name floats over the covers instead of sitting in its own line above
/// them — same "rectangle behind text" badge look as MediaDetailView's
/// "Completato" badge — since there's no spare vertical room to give it a
/// separate row without growing past that shared height.
struct LibrarySubfolderRow: View {
    let subfolder: LibraryFolder

    private let posterWidth: CGFloat = 70
    private let posterHeight: CGFloat = 105
    private let revealWidth: CGFloat = 47
    /// Same width as a real poster and fully uncovered, matching LibraryFolderRow.
    private var badgeWidth: CGFloat { posterWidth }
    private let maxVisible = 5

    private var allItemsNewestFirst: [LibraryItem] {
        subfolder.allItems.sorted { $0.dateAdded > $1.dateAdded }
    }

    private var visibleItems: [LibraryItem] {
        Array(allItemsNewestFirst.prefix(maxVisible))
    }

    private var remainingCount: Int {
        max(0, allItemsNewestFirst.count - maxVisible)
    }

    private var contentWidth: CGFloat {
        if visibleItems.isEmpty {
            return posterWidth
        } else if remainingCount > 0 {
            return CGFloat(visibleItems.count) * revealWidth + badgeWidth
        } else {
            return CGFloat(visibleItems.count - 1) * revealWidth + posterWidth
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if visibleItems.isEmpty {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.white.opacity(0.08))
                    .frame(width: posterWidth, height: posterHeight)
                    .overlay(Image(systemName: "folder").foregroundStyle(.white.opacity(0.4)))
            } else {
                // Drawn first (bottom of the stack) so the last real poster sits
                // on top of the badge's leading edge instead of the other way
                // round — same fix as LibraryFolderRow.
                if remainingCount > 0 {
                    remainingBadge
                        .offset(x: CGFloat(visibleItems.count) * revealWidth)
                }
                ForEach(Array(visibleItems.enumerated()).reversed(), id: \.element.id) { index, item in
                    posterCard(for: item)
                        .offset(x: CGFloat(index) * revealWidth)
                }
            }

            Text(subfolder.name)
                .font(.caption)
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.vertical, 4)
                .padding(.horizontal, 8)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
                .padding(6)
        }
        .frame(width: contentWidth, height: posterHeight, alignment: .leading)
        .padding(.vertical, 4)
    }

    private func posterURL(for item: LibraryItem) -> URL? {
        if let externalPoster = item.moduleSource?.posterURL {
            return URL(string: externalPoster)
        }
        return item.posterPath.flatMap { URL(string: "\(TMDBService.posterImageBaseURL)\($0)") }
    }

    @ViewBuilder
    private func posterCard(for item: LibraryItem) -> some View {
        AsyncImage(url: posterURL(for: item)) { phase in
            if case .success(let image) = phase {
                image.resizable().aspectRatio(contentMode: .fill)
            } else {
                Rectangle()
                    .fill(Color.white.opacity(0.1))
                    .overlay(Image(systemName: item.isMovie ? "film" : "tv").foregroundStyle(.white.opacity(0.4)))
            }
        }
        .frame(width: posterWidth, height: posterHeight)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.black.opacity(0.35), lineWidth: 1))
        .shadow(color: .black.opacity(0.3), radius: 3, x: 1, y: 1)
    }

    private var remainingBadge: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(Color.white.opacity(0.1))
            .frame(width: badgeWidth, height: posterHeight)
            .overlay(
                Text("+\(remainingCount)")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(0.8))
            )
    }
}

extension View {
    /// Presents the "Rinomina titolo" alert whenever `item` is set (set it from
    /// a row's context menu). Attached once per library list, not per row, so
    /// every library screen shares this one alert instead of repeating it.
    func libraryTitleRename(item: Binding<LibraryItem?>) -> some View {
        modifier(LibraryTitleRenameModifier(item: item))
    }
}

private struct LibraryTitleRenameModifier: ViewModifier {
    @Binding var item: LibraryItem?
    @State private var text = ""

    func body(content: Content) -> some View {
        content
            .alert(
                "Rinomina titolo",
                isPresented: Binding(
                    get: { item != nil },
                    set: { if !$0 { item = nil } }
                )
            ) {
                TextField(item?.title ?? "", text: $text)
                Button("Salva") {
                    guard let item else { return }
                    LibraryManager.shared.setCustomTitle(text, forItemId: item.id, isMovie: item.isMovie)
                }
                if item?.customTitle != nil {
                    Button("Ripristina originale", role: .destructive) {
                        guard let item else { return }
                        LibraryManager.shared.setCustomTitle(nil, forItemId: item.id, isMovie: item.isMovie)
                    }
                }
                Button("Annulla", role: .cancel) {}
            } message: {
                Text("Il titolo scritto qui viene usato anche per cercare gli episodi nei moduli.")
            }
            .onChange(of: item) { newItem in
                text = newItem?.displayTitle ?? ""
            }
    }
}
