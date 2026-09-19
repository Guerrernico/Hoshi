//
//  GingaModuleTitlePicker.swift
//  Hoshi
//
//  Lets the user choose which of a module's own titles GingaDetailView
//  actually reads chapters from. A module's search for "Spider-Man" returns
//  dozens of same-named volumes; the automatic best-match-by-name pick can't
//  tell them apart and often lands on a different one than the one saved
//  from Comic Vine/AniList — this is the manual override, remembered per
//  (saved title, module) so the reader keeps opening the same one.
//

import AidokuRunner
import SwiftUI

/// What was picked for one module — enough to reopen that exact title later
/// without needing it to show up in a fresh search's results again.
struct GingaModuleChoice: Codable {
    let title: String
    let imageURL: String?
    /// Set for a plain JS module: that module's own detail-page URL for it.
    let jsHref: String?
    /// Set for an Aidoku (.aix) source: the whole search-result Manga, since
    /// fetching its chapters needs the object itself, not just a URL.
    let aidokuManga: AidokuRunner.Manga?
}

/// UserDefaults-backed, one entry per (kind, saved title, module) — small
/// enough (a few KB at most per pick) that a single JSON blob is fine.
final class GingaModuleChoiceStore {
    static let shared = GingaModuleChoiceStore()
    private init() {}

    private let defaultsKey = "gingaModuleChoices"

    private func storageKey(kind: GingaModuleKind, itemId: Int, moduleId: String) -> String {
        "\(kind.rawValue)_\(itemId)_\(moduleId)"
    }

    private func load() -> [String: GingaModuleChoice] {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let map = try? JSONDecoder().decode([String: GingaModuleChoice].self, from: data) else {
            return [:]
        }
        return map
    }

    func choice(kind: GingaModuleKind, itemId: Int, moduleId: String) -> GingaModuleChoice? {
        load()[storageKey(kind: kind, itemId: itemId, moduleId: moduleId)]
    }

    /// `nil` clears the manual pick, going back to the automatic best match.
    func setChoice(_ choice: GingaModuleChoice?, kind: GingaModuleKind, itemId: Int, moduleId: String) {
        var map = load()
        map[storageKey(kind: kind, itemId: itemId, moduleId: moduleId)] = choice
        guard let data = try? JSONEncoder().encode(map) else { return }
        UserDefaults.standard.set(data, forKey: defaultsKey)
    }
}

struct GingaModuleCandidate: Identifiable {
    /// The module's own detail URL (JS) or manga key (Aidoku) — unique per
    /// title within one module.
    let id: String
    let title: String
    let imageURL: String?
    /// Whatever the module gives beyond the title to tell same-named entries
    /// apart — a JS module's URL path (usually carries the year/slug), an
    /// Aidoku source's first author.
    let detail: String?
    let score: Double
    let choice: GingaModuleChoice
}

struct GingaModuleCandidateGroup: Identifiable {
    /// Service UUID string (JS) or Aidoku source key.
    let id: String
    let moduleName: String
    let candidates: [GingaModuleCandidate]
    let selectedId: String?
    /// True when `selectedId` comes from a saved manual pick rather than the
    /// automatic best match.
    let isPinned: Bool

    var selectedCandidate: GingaModuleCandidate? {
        candidates.first { $0.id == selectedId }
    }
}

struct GingaModuleTitlePickerSheet: View {
    let groups: [GingaModuleCandidateGroup]
    let searchTitle: String
    /// A `nil` candidate means "back to automatic".
    let onSelect: (GingaModuleCandidateGroup, GingaModuleCandidate?) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                HoshiBackground()

                List {
                    Section {
                        Text("Risultati dei moduli per \"\(searchTitle)\". Scegli quale titolo usare: è quello da cui verranno letti i capitoli. Non lo trovi? Cambia il titolo di ricerca con la matita accanto al nome.")
                            .font(.caption)
                            .foregroundStyle(.gray)
                            .listRowBackground(Color.clear)
                    }

                    ForEach(groups) { group in
                        Section(group.moduleName) {
                            if group.isPinned {
                                Button {
                                    onSelect(group, nil)
                                    dismiss()
                                } label: {
                                    Label("Automatico (migliore corrispondenza)", systemImage: "wand.and.stars")
                                        .foregroundStyle(HoshiPalette.uiAccent)
                                }
                            }

                            if group.candidates.isEmpty {
                                Text("Nessun risultato per questa ricerca.")
                                    .foregroundStyle(.secondary)
                            }

                            ForEach(group.candidates) { candidate in
                                Button {
                                    onSelect(group, candidate)
                                    dismiss()
                                } label: {
                                    candidateRow(candidate, isSelected: candidate.id == group.selectedId)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .listRowBackground(Color.white.opacity(0.06))
                    }
                }
                .scrollContentBackground(.hidden)
                .scrollIndicators(.visible)
            }
            .navigationTitle("Scegli il titolo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Chiudi") { dismiss() }
                        .foregroundStyle(.white)
                }
            }
        }
        .tint(.white)
    }

    private func candidateRow(_ candidate: GingaModuleCandidate, isSelected: Bool) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: candidate.imageURL.flatMap { URL(string: $0) }) { phase in
                if case .success(let image) = phase {
                    image.resizable().aspectRatio(contentMode: .fill)
                } else {
                    Rectangle()
                        .fill(Color.white.opacity(0.1))
                        .overlay(Image(systemName: "book").foregroundStyle(.white.opacity(0.4)))
                }
            }
            .frame(width: 44, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 3) {
                Text(candidate.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                if let detail = candidate.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(.gray)
                        .lineLimit(1)
                }
                Text("\(Int(candidate.score * 100))% simile")
                    .font(.caption2)
                    .foregroundStyle(.gray)
            }

            Spacer()

            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(HoshiPalette.uiAccent)
            }
        }
        .contentShape(Rectangle())
    }
}
