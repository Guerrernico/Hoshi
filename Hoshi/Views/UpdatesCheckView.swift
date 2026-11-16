//
//  UpdatesCheckView.swift
//  Hoshi
//
//  The "controlla aggiornamenti" screen, reached from the bell button next
//  to Moduli on Scopri. The check itself (UpdatesChecker.run()) only ever
//  fires from this view's own .task — never on app launch, never on a
//  timer, never in the background. Opening it is the trigger.
//

import SwiftUI

struct UpdatesCheckView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var checker = UpdatesChecker.shared
    @ObservedObject private var history = UpdatesHistoryManager.shared
    @State private var hasRun = false
    @State private var selectedItem: MediaCardItem?

    private var hasNothingToCheck: Bool {
        LibraryManager.shared.notificationEnabledItems().isEmpty || ServiceManager.shared.notificationEnabledServices.isEmpty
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
                        message: "Nessun nuovo episodio trovato sui moduli selezionati negli ultimi giorni."
                    )
                } else {
                    List {
                        ForEach(history.recent) { result in
                            Button {
                                selectedItem = mediaCardItem(for: result.item)
                            } label: {
                                UpdateResultRow(result: result)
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
                    MediaDetailView(item: selectedItem)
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

    private func mediaCardItem(for item: LibraryItem) -> MediaCardItem {
        MediaCardItem(
            id: item.id,
            title: item.displayTitle,
            posterPath: item.posterPath,
            backdropPath: nil,
            mediaType: item.isMovie ? .movie : .tv,
            year: nil,
            voteAverage: nil
        )
    }
}

private struct UpdateResultRow: View {
    let result: UpdateResult

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: posterURL) { phase in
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
                Text(result.item.displayTitle)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(.white)
                    .lineLimit(2)
                Text(subtitle)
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

    private var subtitle: String {
        result.isMovie
            ? "Disponibile su \(result.serviceName)"
            : "Episodio \(formattedNumber) su \(result.serviceName)"
    }

    private var formattedNumber: String {
        result.newNumber.truncatingRemainder(dividingBy: 1) == 0
            ? String(Int(result.newNumber))
            : String(result.newNumber)
    }

    private var posterURL: URL? {
        guard let path = result.item.posterPath else { return nil }
        return URL(string: "\(TMDBService.posterImageBaseURL)\(path)")
    }
}

private struct UpdatesToolbarButton: View {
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
            UpdatesCheckView()
        }
    }
}

extension View {
    /// Top-right button shown only on Scopri, next to Moduli.
    func hoshiUpdatesToolbarButton() -> some View {
        toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                UpdatesToolbarButton()
            }
        }
    }
}
