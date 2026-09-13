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

    @State private var genres: [String] = []
    @State private var totalEpisodes: Int?
    @State private var watchedEpisodes: Int = 0
    @State private var nextEpisodeText: String?
    @State private var isMovieWatched = false
    @State private var movieProgress: Double = 0

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AsyncImage(url: item.posterPath.flatMap { URL(string: "\(TMDBService.posterImageBaseURL)\($0)") }) { phase in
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
                Text(item.title)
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
        }
        .padding(.vertical, 4)
        .task { await loadDetails() }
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

/// The list row for a subfolder inside a folder — no episode/genre data,
/// just its name and how many titles it holds.
struct LibrarySubfolderRow: View {
    let subfolder: LibraryFolder

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.white.opacity(0.08))
                .frame(width: 70, height: 105)
                .overlay(
                    Image(systemName: "folder.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(.white.opacity(0.6))
                )

            VStack(alignment: .leading, spacing: 5) {
                Text(subfolder.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)

                Text("\(subfolder.items.count) titoli")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
    }
}
