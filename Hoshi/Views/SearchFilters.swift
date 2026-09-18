//
//  SearchFilters.swift
//  Hoshi
//
//  Search filters screen, styled after Eclipse's Browse filter panel
//  (SearchView.swift's BrowseMediaView: the filter-chip grid with Menu
//  dropdowns, active-count badge, and reset button).
//
//  Eclipse's filters run against a single, pre-chosen media type queried
//  through TMDB's /discover endpoint (server-side filtering, including
//  country and age-rating certification). Hoshi's search is a single mixed
//  movie+TV list from /search/multi, which doesn't return certification or
//  a movie's origin country at all — so Country and Age Rating aren't
//  included here; the rest (genres, excluded genres, years, excluded years,
//  sort, minimum rating) are applied client-side to the fetched results.
//

import SwiftUI

struct SearchGenre: Identifiable, Hashable {
    let id: Int
    let name: String

    /// Union of Eclipse's movie + TV genre lists (some genres, like "Azione"
    /// vs "Azione & Avventura", exist as separate TMDB genre ids because our
    /// search results mix movies and TV shows together).
    static let all: [SearchGenre] = [
        SearchGenre(id: 28, name: "Azione"),
        SearchGenre(id: 10759, name: "Azione & Avventura"),
        SearchGenre(id: 12, name: "Avventura"),
        SearchGenre(id: 16, name: "Animazione"),
        SearchGenre(id: 35, name: "Commedia"),
        SearchGenre(id: 80, name: "Crime"),
        SearchGenre(id: 99, name: "Documentario"),
        SearchGenre(id: 18, name: "Dramma"),
        SearchGenre(id: 10751, name: "Famiglia"),
        SearchGenre(id: 14, name: "Fantasy"),
        SearchGenre(id: 10762, name: "Kids"),
        SearchGenre(id: 36, name: "Storia"),
        SearchGenre(id: 27, name: "Horror"),
        SearchGenre(id: 10402, name: "Musica"),
        SearchGenre(id: 9648, name: "Mistero"),
        SearchGenre(id: 10763, name: "News"),
        SearchGenre(id: 10764, name: "Reality"),
        SearchGenre(id: 10749, name: "Romantico"),
        SearchGenre(id: 878, name: "Fantascienza"),
        SearchGenre(id: 10765, name: "Fantascienza & Fantasy"),
        SearchGenre(id: 10766, name: "Soap"),
        SearchGenre(id: 10767, name: "Talk"),
        SearchGenre(id: 10770, name: "Film TV"),
        SearchGenre(id: 53, name: "Thriller"),
        SearchGenre(id: 10752, name: "Guerra"),
        SearchGenre(id: 10768, name: "Guerra & Politica"),
        SearchGenre(id: 37, name: "Western")
    ]
}

enum SearchSort: String, CaseIterable, Identifiable {
    case popularity
    case newest
    case oldest
    case rank
    case title

    var id: String { rawValue }

    var title: String {
        switch self {
        case .popularity: return "Più popolari"
        case .newest: return "Più recenti"
        case .oldest: return "Meno recenti"
        case .rank: return "Voto"
        case .title: return "Titolo A-Z"
        }
    }
}

struct SearchFilterConfiguration: Equatable {
    var selectedGenreIDs: Set<Int> = []
    var excludedGenreIDs: Set<Int> = []
    var selectedYears: Set<Int> = []
    var excludedYears: Set<Int> = []
    var sort: SearchSort = .popularity
    var minimumRating: Double = 0

    var isActive: Bool {
        !selectedGenreIDs.isEmpty
            || !excludedGenreIDs.isEmpty
            || !selectedYears.isEmpty
            || !excludedYears.isEmpty
            || sort != .popularity
            || minimumRating > 0
    }

    var activeCount: Int {
        var count = 0
        if !selectedGenreIDs.isEmpty { count += 1 }
        if !excludedGenreIDs.isEmpty { count += 1 }
        if !selectedYears.isEmpty { count += 1 }
        if !excludedYears.isEmpty { count += 1 }
        if sort != .popularity { count += 1 }
        if minimumRating > 0 { count += 1 }
        return count
    }

    /// Applies the filter to already-fetched search results (client-side,
    /// since /search/multi doesn't support server-side discover filtering).
    func apply(to items: [MediaCardItem]) -> [MediaCardItem] {
        var result = items

        if !selectedGenreIDs.isEmpty {
            result = result.filter { !Set($0.genreIds).isDisjoint(with: selectedGenreIDs) }
        }
        if !excludedGenreIDs.isEmpty {
            result = result.filter { Set($0.genreIds).isDisjoint(with: excludedGenreIDs) }
        }
        if !selectedYears.isEmpty {
            result = result.filter { item in
                guard let year = item.year.flatMap(Int.init) else { return false }
                return selectedYears.contains(year)
            }
        }
        if !excludedYears.isEmpty {
            result = result.filter { item in
                guard let year = item.year.flatMap(Int.init) else { return true }
                return !excludedYears.contains(year)
            }
        }
        if minimumRating > 0 {
            result = result.filter { ($0.voteAverage ?? 0) >= minimumRating }
        }

        switch sort {
        case .popularity:
            result.sort { $0.popularity > $1.popularity }
        case .newest:
            result.sort { ($0.year ?? "0") > ($1.year ?? "0") }
        case .oldest:
            result.sort { ($0.year ?? "9999") < ($1.year ?? "9999") }
        case .rank:
            result.sort { ($0.voteAverage ?? 0) > ($1.voteAverage ?? 0) }
        case .title:
            result.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        }

        return result
    }
}

struct SearchFiltersView: View {
    @Binding var filters: SearchFilterConfiguration
    /// Called after this sheet has dismissed itself — DiscoverView presents
    /// ModuleCatalogSearchView from there rather than nesting a second sheet
    /// on top of this one.
    var onSearchViaModule: () -> Void
    @Environment(\.dismiss) private var dismiss

    private var availableYears: [Int] {
        let currentYear = Calendar.current.component(.year, from: Date())
        return Array(stride(from: currentYear, through: 1950, by: -1))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                HoshiBackground()

                ScrollView {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 150), spacing: 10)],
                        alignment: .leading,
                        spacing: 10
                    ) {
                        genreMenu
                        excludedGenreMenu
                        yearMenu
                        excludedYearMenu
                        sortMenu
                        ratingMenu
                        moduleSearchButton

                        if filters.isActive {
                            resetButton
                        }
                    }
                    .padding()
                }
            }
            .navigationTitle("Filtri")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fine") { dismiss() }
                }
            }
        }
        .tint(.white)
        .preferredColorScheme(.dark)
    }

    private var selectedGenreNames: String {
        summary(SearchGenre.all.filter { filters.selectedGenreIDs.contains($0.id) }.map(\.name), empty: "Qualsiasi genere")
    }

    private var excludedGenreNames: String {
        summary(SearchGenre.all.filter { filters.excludedGenreIDs.contains($0.id) }.map(\.name), empty: "Nessuno")
    }

    private var selectedYearNames: String {
        summary(filters.selectedYears.sorted(by: >).map(String.init), empty: "Qualsiasi anno")
    }

    private var excludedYearNames: String {
        summary(filters.excludedYears.sorted(by: >).map(String.init), empty: "Nessuno")
    }

    private var minimumRatingLabel: String {
        filters.minimumRating > 0 ? "\(Int(filters.minimumRating))+ stelle" : "Qualsiasi voto"
    }

    private func summary(_ values: [String], empty: String) -> String {
        guard !values.isEmpty else { return empty }
        if values.count <= 2 { return values.joined(separator: ", ") }
        return "\(values.count) selezionati"
    }

    private var genreMenu: some View {
        Menu {
            Button {
                filters.selectedGenreIDs = []
            } label: {
                menuRow("Qualsiasi genere", isSelected: filters.selectedGenreIDs.isEmpty)
            }
            ForEach(SearchGenre.all) { genre in
                Button {
                    toggle(genre.id, in: &filters.selectedGenreIDs)
                } label: {
                    menuRow(genre.name, isSelected: filters.selectedGenreIDs.contains(genre.id))
                }
            }
        } label: {
            filterChip(title: "Generi", value: selectedGenreNames, systemImage: "theatermasks.fill")
        }
    }

    private var excludedGenreMenu: some View {
        Menu {
            Button {
                filters.excludedGenreIDs = []
            } label: {
                menuRow("Escludi nessuno", isSelected: filters.excludedGenreIDs.isEmpty)
            }
            ForEach(SearchGenre.all) { genre in
                Button {
                    toggle(genre.id, in: &filters.excludedGenreIDs)
                } label: {
                    menuRow(genre.name, isSelected: filters.excludedGenreIDs.contains(genre.id))
                }
            }
        } label: {
            filterChip(title: "Escludi generi", value: excludedGenreNames, systemImage: "theatermasks")
        }
    }

    private var yearMenu: some View {
        Menu {
            Button {
                filters.selectedYears = []
            } label: {
                menuRow("Qualsiasi anno", isSelected: filters.selectedYears.isEmpty)
            }
            ForEach(availableYears, id: \.self) { year in
                Button {
                    toggle(year, in: &filters.selectedYears)
                } label: {
                    menuRow("\(year)", isSelected: filters.selectedYears.contains(year))
                }
            }
        } label: {
            filterChip(title: "Anno", value: selectedYearNames, systemImage: "calendar")
        }
    }

    private var excludedYearMenu: some View {
        Menu {
            Button {
                filters.excludedYears = []
            } label: {
                menuRow("Escludi nessuno", isSelected: filters.excludedYears.isEmpty)
            }
            ForEach(availableYears, id: \.self) { year in
                Button {
                    toggle(year, in: &filters.excludedYears)
                } label: {
                    menuRow("\(year)", isSelected: filters.excludedYears.contains(year))
                }
            }
        } label: {
            filterChip(title: "Escludi anni", value: excludedYearNames, systemImage: "calendar.badge.minus")
        }
    }

    private var sortMenu: some View {
        Menu {
            ForEach(SearchSort.allCases) { option in
                Button {
                    filters.sort = option
                } label: {
                    menuRow(option.title, isSelected: filters.sort == option)
                }
            }
        } label: {
            filterChip(title: "Ordina", value: filters.sort.title, systemImage: "arrow.up.arrow.down")
        }
    }

    private var ratingMenu: some View {
        Menu {
            Button {
                filters.minimumRating = 0
            } label: {
                menuRow("Qualsiasi voto", isSelected: filters.minimumRating == 0)
            }
            ForEach([5, 6, 7, 8, 9], id: \.self) { star in
                Button {
                    filters.minimumRating = Double(star)
                } label: {
                    menuRow("\(star)+ stelle", isSelected: Int(filters.minimumRating) == star)
                }
            }
        } label: {
            filterChip(title: "Voto", value: minimumRatingLabel, systemImage: "star.fill")
        }
    }

    private var moduleSearchButton: some View {
        Button {
            dismiss()
            onSearchViaModule()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "puzzlepiece.extension.fill")
                    .font(.system(size: 13, weight: .semibold))
                Text("Cerca in un modulo")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(Color.white.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }

    private var resetButton: some View {
        Button {
            filters = SearchFilterConfiguration()
        } label: {
            Label("Reimposta", systemImage: "arrow.counterclockwise")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .background(Color.white.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }

    private func filterChip(title: String, value: String, systemImage: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.gray)
                Text(value)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
            }

            Image(systemName: "chevron.down")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.gray)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .background(Color.white.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func menuRow(_ title: String, isSelected: Bool) -> some View {
        HStack {
            Text(title)
            if isSelected {
                Image(systemName: "checkmark")
            }
        }
    }

    private func toggle(_ value: Int, in set: inout Set<Int>) {
        if set.contains(value) {
            set.remove(value)
        } else {
            set.insert(value)
        }
    }
}
