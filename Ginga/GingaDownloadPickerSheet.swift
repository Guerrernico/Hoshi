//
//  GingaDownloadPickerSheet.swift
//  Hoshi
//
//  Opened by the download button next to GingaDetailView's own "Continua/
//  Inizia a leggere" — lets the user multi-select which chapters to
//  download instead of asking module-then-chapter one at a time. Only one
//  module choice for the whole batch (not a picker per chapter, which
//  would mean a dialog per selection): when more than one module actually
//  has chapters for this title, a top picker chooses which one to prefer,
//  falling back to whichever a given chapter otherwise has when the
//  preferred one doesn't (e.g. a module missing a specific chapter).
//

import SwiftUI

struct GingaDownloadPickerSheet: View {
    let itemId: Int
    let kind: GingaModuleKind
    let mangaTitle: String
    let coverURL: String?
    let chapters: [(number: Double, sources: [MangaChapterSource])]

    @Environment(\.dismiss) private var dismiss
    @StateObject private var downloadManager = MangaDownloadManager.shared
    @State private var selectedNumbers: Set<Double> = []
    @State private var preferredSourceName: String?

    private var availableSourceNames: [String] {
        var seen = Set<String>()
        return chapters.flatMap(\.sources).map(\.sourceName).filter { seen.insert($0).inserted }
    }

    private func source(for entry: (number: Double, sources: [MangaChapterSource])) -> MangaChapterSource? {
        if let preferredSourceName, let match = entry.sources.first(where: { $0.sourceName == preferredSourceName }) {
            return match
        }
        return entry.sources.first
    }

    private func status(for number: Double) -> MangaDownloadStatus? {
        downloadManager.status(itemId: itemId, kind: kind, chapterNumber: number)
    }

    /// Only chapters not already completed/downloading/queued count
    /// toward "select all" / can be picked at all — a failed one can be
    /// re-selected (enqueuing it again restarts it), same rule
    /// MangaDownloadManager.enqueue itself already applies.
    private var selectableNumbers: [Double] {
        chapters.map(\.number).filter { number in
            let s = status(for: number)
            return s == nil || s == .failed
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                HoshiBackground()

                List {
                    if availableSourceNames.count > 1 {
                        Section("Modulo preferito") {
                            Picker("Modulo", selection: Binding(
                                get: { preferredSourceName ?? availableSourceNames.first ?? "" },
                                set: { preferredSourceName = $0 }
                            )) {
                                ForEach(availableSourceNames, id: \.self) { name in
                                    Text(name).tag(name)
                                }
                            }
                            .tint(.white)
                        }
                        .listRowBackground(Color.white.opacity(0.06))
                    }

                    Section {
                        ForEach(chapters.reversed(), id: \.number) { entry in
                            chapterRow(entry)
                        }
                    } header: {
                        HStack {
                            Text(kind == .manga ? "Capitoli" : "Numeri")
                            Spacer()
                            if !selectableNumbers.isEmpty {
                                Button(selectedNumbers.count == selectableNumbers.count ? "Deseleziona tutti" : "Seleziona tutti") {
                                    if selectedNumbers.count == selectableNumbers.count {
                                        selectedNumbers.removeAll()
                                    } else {
                                        selectedNumbers = Set(selectableNumbers)
                                    }
                                }
                                .font(.caption)
                            }
                        }
                    }
                    .listRowBackground(Color.white.opacity(0.06))
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Scarica capitoli")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Annulla") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Scarica (\(selectedNumbers.count))") {
                        startDownloads()
                        dismiss()
                    }
                    .disabled(selectedNumbers.isEmpty)
                }
            }
        }
        .tint(.white)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func chapterRow(_ entry: (number: Double, sources: [MangaChapterSource])) -> some View {
        let entryStatus = status(for: entry.number)
        let isSelectable = entryStatus == nil || entryStatus == .failed
        Button {
            guard isSelectable else { return }
            if selectedNumbers.contains(entry.number) {
                selectedNumbers.remove(entry.number)
            } else {
                selectedNumbers.insert(entry.number)
            }
        } label: {
            HStack {
                Image(systemName: selectedNumbers.contains(entry.number) ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selectedNumbers.contains(entry.number) ? HoshiPalette.uiAccent : .gray)
                Text((kind == .manga ? "Capitolo " : "Numero ") + formattedNumber(entry.number))
                    .foregroundStyle(.white)
                Spacer()
                statusLabel(entryStatus)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isSelectable)
        .opacity(isSelectable ? 1 : 0.5)
    }

    @ViewBuilder
    private func statusLabel(_ status: MangaDownloadStatus?) -> some View {
        switch status {
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .downloading, .queued:
            ProgressView().controlSize(.small)
        case .failed:
            Image(systemName: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.red)
        case nil:
            EmptyView()
        }
    }

    private func startDownloads() {
        for number in selectedNumbers {
            guard let entry = chapters.first(where: { $0.number == number }), let source = source(for: entry) else { continue }
            downloadManager.enqueue(itemId: itemId, kind: kind, mangaTitle: mangaTitle, coverURL: coverURL, chapterNumber: number, source: source)
        }
    }

    private func formattedNumber(_ number: Double) -> String {
        number.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(number)) : String(number)
    }
}
