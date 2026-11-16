//
//  MangaUpdatesCheckView.swift
//  Hoshi
//
//  Manga/comics mirror of Hoshi/Views/UpdatesCheckView.swift — reached from
//  the bell button next to Moduli on the Manga/Comics section's Scopri.
//  Same on-open-only trigger, no background/scheduled checking.
//

import SwiftUI

struct MangaUpdatesCheckView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var checker = MangaUpdatesChecker.shared
    @ObservedObject private var history = GingaUpdatesHistoryManager.shared
    @State private var hasRun = false
    @State private var selectedItem: MangaUpdateResult?

    private var hasNothingToCheck: Bool {
        let noItems = GingaLibraryManager.shared.notificationEnabledItems(kind: .manga).isEmpty
            && GingaLibraryManager.shared.notificationEnabledItems(kind: .comic).isEmpty
        return noItems || MangaServiceManager.shared.notificationEnabledServices.isEmpty
    }

    var body: some View {
        NavigationStack {
            ZStack {
                HoshiBackground()

                if hasNothingToCheck {
                    ContentUnavailableCompat(
                        systemImage: "bell.slash",
                        title: "Nessun controllo configurato",
                        message: "Attiva le notifiche su almeno un titolo della libreria (tenendo premuto su di esso) e su almeno un modulo (schermata Moduli) per usare questa funzione."
                    )
                } else if checker.isChecking {
                    VStack(spacing: 16) {
                        ProgressView().tint(.white).scaleEffect(1.5)
                        Text(checker.progressText)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.7))
                    }
                } else if hasRun && history.recent.isEmpty {
                    ContentUnavailableCompat(
                        systemImage: "checkmark.circle",
                        title: "Nessuna novità",
                        message: "Nessun nuovo capitolo trovato sui moduli selezionati negli ultimi giorni."
                    )
                } else {
                    List {
                        ForEach(history.recent) { result in
                            Button {
                                selectedItem = result
                            } label: {
                                MangaUpdateResultRow(result: result)
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(Color.clear)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle("Aggiornamenti")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Chiudi") { dismiss() }
                        .foregroundStyle(.white)
                }
            }
            .navigationDestination(isPresented: isShowingDetail) {
                if let selectedItem {
                    GingaDetailView(
                        itemId: selectedItem.item.id,
                        title: selectedItem.item.title,
                        coverURL: selectedItem.item.coverURL,
                        statusText: nil,
                        kind: selectedItem.kind
                    )
                }
            }
            .task {
                guard !hasRun, !hasNothingToCheck else { return }
                hasRun = true
                let fresh = await checker.run()
                history.add(fresh)
            }
        }
        .tint(.white)
    }

    private var isShowingDetail: Binding<Bool> {
        Binding(
            get: { selectedItem != nil },
            set: { isPresented in if !isPresented { selectedItem = nil } }
        )
    }
}

private struct MangaUpdateResultRow: View {
    let result: MangaUpdateResult

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: URL(string: result.item.coverURL ?? "")) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().aspectRatio(2 / 3, contentMode: .fill)
                default:
                    Color.white.opacity(0.08)
                }
            }
            .frame(width: 50, height: 75)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 4) {
                Text(result.item.title)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(.white)
                    .lineLimit(2)
                Text("Capitolo \(formattedNumber) su \(result.serviceName)")
                    .font(.caption)
                    .foregroundStyle(.gray)
                Text(result.foundAt, format: .relative(presentation: .named))
                    .font(.caption2)
                    .foregroundStyle(.gray.opacity(0.7))
            }

            Spacer()
        }
        .padding(12)
        .hoshiFrostedBackground()
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var formattedNumber: String {
        result.newChapter.truncatingRemainder(dividingBy: 1) == 0
            ? String(Int(result.newChapter))
            : String(result.newChapter)
    }
}

private struct MangaUpdatesToolbarButton: View {
    @State private var showingUpdates = false

    var body: some View {
        Button {
            showingUpdates = true
        } label: {
            Image(systemName: "bell")
                .foregroundStyle(.white)
        }
        .accessibilityLabel("Aggiornamenti")
        .sheet(isPresented: $showingUpdates) {
            MangaUpdatesCheckView()
        }
    }
}

extension View {
    /// Top-right button shown only on the Manga/Comics section's Scopri tab.
    func hoshiMangaUpdatesToolbarButton() -> some View {
        toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                MangaUpdatesToolbarButton()
            }
        }
    }
}
