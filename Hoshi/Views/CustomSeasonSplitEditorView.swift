//
//  CustomSeasonSplitEditorView.swift
//  Hoshi
//
//  Lets the user re-split one TMDB season (e.g. a 60-episode "Stagione 1"
//  TMDB never broke into the show's real 3 broadcast cours) into several
//  seasons shown as separate tabs on the detail screen — see
//  CustomSeasonManager for why and how this is stored.
//

import SwiftUI

struct CustomSeasonSplitEditorView: View {
    let showId: Int
    let season: TMDBSeason

    @ObservedObject private var manager = CustomSeasonManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var newSplitStartText = ""
    @State private var newSplitTitle = ""
    @State private var errorMessage: String?

    private var splits: [CustomSeasonSplit] {
        manager.splits(showId: showId, seasonNumber: season.seasonNumber)
    }

    private var totalEpisodes: Int { season.episodeCount ?? 0 }

    var body: some View {
        NavigationStack {
            ZStack {
                HoshiBackground()

                Form {
                    Section {
                        Text(
                            totalEpisodes > 0
                                ? "\"\(season.name)\" ha \(totalEpisodes) episodi su TMDB. Indica da quale episodio inizia ogni nuova stagione — il resto resta in quella precedente."
                                : "Indica da quale episodio inizia ogni nuova stagione — il resto resta in quella precedente."
                        )
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    }
                    .listRowBackground(Color.clear)

                    if !splits.isEmpty {
                        Section("Divisioni attuali") {
                            ForEach(splits) { split in
                                HStack {
                                    Text(split.title)
                                        .foregroundStyle(.white)
                                    Spacer()
                                    Text("da ep. \(split.startEpisode)")
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .onDelete { offsets in
                                var updated = splits
                                updated.remove(atOffsets: offsets)
                                manager.setSplits(updated, showId: showId, seasonNumber: season.seasonNumber)
                            }
                        }
                        .listRowBackground(Color.white.opacity(0.06))
                    }

                    Section("Nuova divisione") {
                        TextField("Titolo (es. Stagione 2)", text: $newSplitTitle)
                        TextField("Episodio di inizio", text: $newSplitStartText)
                            .keyboardType(.numberPad)
                        Button("Aggiungi") { addSplit() }
                            .disabled(newSplitTitle.trimmingCharacters(in: .whitespaces).isEmpty || newSplitStartText.isEmpty)
                    }
                    .listRowBackground(Color.white.opacity(0.06))

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .listRowBackground(Color.clear)
                    }

                    if !splits.isEmpty {
                        Section {
                            Button("Ripristina stagione unica", role: .destructive) {
                                manager.setSplits([], showId: showId, seasonNumber: season.seasonNumber)
                            }
                        }
                        .listRowBackground(Color.white.opacity(0.06))
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Dividi stagione")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Fatto") { dismiss() }
                }
            }
        }
    }

    private func addSplit() {
        guard let start = Int(newSplitStartText) else {
            errorMessage = "Numero episodio non valido."
            return
        }
        guard start > 1 else {
            errorMessage = "La prima stagione parte già dall'episodio 1."
            return
        }
        if totalEpisodes > 0 && start > totalEpisodes {
            errorMessage = "La stagione ha solo \(totalEpisodes) episodi."
            return
        }
        guard !splits.contains(where: { $0.startEpisode == start }) else {
            errorMessage = "C'è già una divisione che parte da questo episodio."
            return
        }

        let title = newSplitTitle.trimmingCharacters(in: .whitespaces)
        var updated = splits
        updated.append(CustomSeasonSplit(startEpisode: start, title: title))
        manager.setSplits(updated, showId: showId, seasonNumber: season.seasonNumber)

        newSplitStartText = ""
        newSplitTitle = ""
        errorMessage = nil
    }
}
