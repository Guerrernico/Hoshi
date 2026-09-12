//
//  EpisodeRow.swift
//  Hoshi
//
//  Adapted from LunaNew's EpisodeCell (vertical layout) — display-only, since
//  Hoshi has no playback/progress-tracking system yet.
//

import SwiftUI

struct EpisodeRow: View {
    let episode: TMDBEpisode

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: episode.fullStillURL) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().aspectRatio(16 / 9, contentMode: .fill)
                default:
                    ZStack {
                        Color.white.opacity(0.08)
                        Image(systemName: "tv")
                            .foregroundStyle(.white.opacity(0.5))
                    }
                }
            }
            .frame(width: 120, height: 68)
            .clipShape(RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Episodio \(episode.episodeNumber)")
                        .font(.caption)
                        .fontWeight(.medium)
                        .foregroundStyle(.gray)

                    Spacer()

                    if episode.voteAverage > 0 || !episode.runtimeFormatted.isEmpty {
                        HStack(spacing: 2) {
                            if episode.voteAverage > 0 {
                                Image(systemName: "star.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.yellow)
                                Text(String(format: "%.1f", episode.voteAverage))
                                    .font(.caption2)
                                    .foregroundStyle(.white)
                            }
                            if !episode.runtimeFormatted.isEmpty {
                                if episode.voteAverage > 0 {
                                    Text("\u{00B7}")
                                        .font(.caption2)
                                        .foregroundStyle(.white)
                                }
                                Text(episode.runtimeFormatted)
                                    .font(.caption2)
                                    .foregroundStyle(.white)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.12))
                        .clipShape(Capsule())
                    }
                }

                if !episode.name.isEmpty {
                    Text(episode.name)
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }

                if let overview = episode.overview, !overview.isEmpty {
                    Text(overview)
                        .font(.caption)
                        .foregroundStyle(.gray)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.white.opacity(0.1), lineWidth: 1)
        )
    }
}
