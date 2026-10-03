//
//  MediaListView.swift
//  Hoshi
//
//  "Anime List"/"Manga List", reached from AccountView's two new links —
//  every entry from the signed-in AniList account's list for that media
//  type (AniListAccountService.fetchMediaList), grouped by status the same
//  way AniList's own site groups a list. Tapping a row opens ScoreEditorSheet
//  to change its score in place (AniListAccountService.updateEntryScore),
//  mirroring what AniList's own list view lets you do from a row.
//

import SwiftUI

struct MediaListView: View {
    let kind: AniListMediaKind
    let userId: Int
    let scoreFormat: AniListScoreFormat

    @State private var entries: [AniListListEntry] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var editingEntry: AniListListEntry?

    private static let statusOrder = ["CURRENT", "REPEATING", "PLANNING", "PAUSED", "COMPLETED", "DROPPED"]

    var body: some View {
        ZStack {
            HoshiBackground()

            if isLoading {
                ProgressView().tint(.white)
            } else if let errorMessage {
                ContentUnavailableCompat(systemImage: "exclamationmark.triangle", title: "Errore", message: errorMessage)
            } else if entries.isEmpty {
                ContentUnavailableCompat(systemImage: "tray", title: "Lista vuota", message: "Non ci sono ancora voci in questa lista.")
            } else {
                listContent
            }
        }
        .navigationTitle(kind == .anime ? "Anime List" : "Manga List")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .tint(.white)
        .task { await load() }
        .sheet(item: $editingEntry) { entry in
            ScoreEditorSheet(entry: entry, scoreFormat: scoreFormat) { newScore in
                apply(newScore, to: entry)
            }
        }
    }

    private var listContent: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                ForEach(groupedStatuses, id: \.self) { status in
                    Text(statusLabel(status))
                        .font(.headline)
                        .foregroundStyle(.white)
                        .padding(.top, 8)

                    ForEach(entriesByStatus[status] ?? []) { entry in
                        entryRow(entry)
                    }
                }
            }
            .padding()
        }
    }

    private var entriesByStatus: [String: [AniListListEntry]] {
        Dictionary(grouping: entries, by: \.status)
    }

    private var groupedStatuses: [String] {
        Self.statusOrder.filter { entriesByStatus[$0]?.isEmpty == false }
    }

    private func entryRow(_ entry: AniListListEntry) -> some View {
        Button {
            editingEntry = entry
        } label: {
            HStack(spacing: 12) {
                AsyncImage(url: entry.coverURL.flatMap(URL.init(string:))) { phase in
                    if case .success(let image) = phase {
                        image.resizable().aspectRatio(contentMode: .fill)
                    } else {
                        Color.white.opacity(0.08)
                    }
                }
                .frame(width: 46, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 8))

                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    Text(progressText(entry))
                        .font(.caption)
                        .foregroundStyle(.gray)
                }

                Spacer()

                scoreBadge(entry.score)
            }
            .padding(10)
            .background(Color.white.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }

    private func scoreBadge(_ score: Double) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "star.fill")
                .font(.caption2)
            Text(score > 0 ? scoreFormat.displayText(for: score) : "—")
                .font(.caption.weight(.semibold))
        }
        .foregroundStyle(score > 0 ? HoshiPalette.uiAccent : .gray)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.08))
        .clipShape(Capsule())
    }

    private func progressText(_ entry: AniListListEntry) -> String {
        guard let total = entry.totalUnits, total > 0 else { return "\(entry.progress)" }
        return "\(entry.progress)/\(total)"
    }

    private func statusLabel(_ status: String) -> String {
        switch status {
        case "CURRENT": return kind == .anime ? "In visione" : "In lettura"
        case "REPEATING": return "In rivisione"
        case "PLANNING": return "Da vedere"
        case "PAUSED": return "In pausa"
        case "COMPLETED": return "Completati"
        case "DROPPED": return "Abbandonati"
        default: return status.capitalized
        }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        do {
            entries = try await AniListAccountService.shared.fetchMediaList(kind: kind, userId: userId)
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func apply(_ newScore: Double, to entry: AniListListEntry) {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        entries[index].score = newScore
    }
}

/// The sheet opened by tapping a row in MediaListView — the control shown
/// adapts to the account's own AniList score format (a slider for the
/// 0-10/0-100 scales, stars for POINT_5, thumbs for POINT_3), the same way
/// AniList's own site adapts its score widget per user setting.
private struct ScoreEditorSheet: View {
    let entry: AniListListEntry
    let scoreFormat: AniListScoreFormat
    let onSave: (Double) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var score: Double
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(entry: AniListListEntry, scoreFormat: AniListScoreFormat, onSave: @escaping (Double) -> Void) {
        self.entry = entry
        self.scoreFormat = scoreFormat
        self.onSave = onSave
        _score = State(initialValue: entry.score)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                HoshiBackground()
                VStack(spacing: 28) {
                    Text(entry.title)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)

                    scoreControl

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                    }

                    Button(action: save) {
                        if isSaving {
                            ProgressView().tint(.white)
                        } else {
                            Text("Salva").fontWeight(.semibold)
                        }
                    }
                    .padding(.horizontal, 32)
                    .padding(.vertical, 12)
                    .background(HoshiPalette.uiAccent.opacity(0.18))
                    .foregroundStyle(HoshiPalette.uiAccent)
                    .clipShape(Capsule())
                    .disabled(isSaving)
                }
                .padding()
            }
            .navigationTitle("Modifica voto")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Annulla") { dismiss() }
                        .foregroundStyle(.white)
                        .disabled(isSaving)
                }
            }
        }
        .tint(.white)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var scoreControl: some View {
        switch scoreFormat {
        case .point5:
            starPicker
        case .point3:
            thumbsPicker
        case .point100, .point10, .point10Decimal:
            sliderPicker
        }
    }

    private var sliderPicker: some View {
        VStack(spacing: 8) {
            Text(score > 0 ? scoreFormat.displayText(for: score) : "—")
                .font(.system(size: 40, weight: .bold))
                .foregroundStyle(.white)
            Slider(value: $score, in: scoreFormat.range, step: scoreFormat.step)
                .tint(HoshiPalette.uiAccent)
                .padding(.horizontal)
        }
    }

    private var starPicker: some View {
        HStack(spacing: 14) {
            ForEach(1...5, id: \.self) { star in
                Image(systemName: Double(star) <= score ? "star.fill" : "star")
                    .font(.system(size: 30))
                    .foregroundStyle(HoshiPalette.uiAccent)
                    .onTapGesture { score = Double(star) }
            }
        }
    }

    private var thumbsPicker: some View {
        HStack(spacing: 28) {
            thumbButton(value: 1, icon: "hand.thumbsdown.fill")
            thumbButton(value: 2, icon: "minus.circle.fill")
            thumbButton(value: 3, icon: "hand.thumbsup.fill")
        }
    }

    private func thumbButton(value: Double, icon: String) -> some View {
        Image(systemName: icon)
            .font(.system(size: 30))
            .foregroundStyle(score == value ? HoshiPalette.uiAccent : .white.opacity(0.35))
            .onTapGesture { score = value }
    }

    private func save() {
        isSaving = true
        errorMessage = nil
        Task {
            do {
                let saved = try await AniListAccountService.shared.updateEntryScore(entryId: entry.id, score: score)
                onSave(saved)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            isSaving = false
        }
    }
}
