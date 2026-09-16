//
//  MangaReaderView.swift
//  Hoshi
//
//  The chapter reader — deliberately bare for this first pass (per request):
//  a plain vertical scroll of full-width page images, prev/next chapter
//  buttons in the toolbar. No zoom, no page counter, no reading-progress
//  tracking yet.
//

import SwiftUI

struct MangaReaderView: View {
    let mangaTitle: String
    /// Every chapter known for this title, ascending by number, each with
    /// every module that had it — same shape MangaDetailView built its list
    /// from, so prev/next here doesn't need to re-search anything.
    let chapters: [(number: Double, sources: [MangaChapterSource])]
    let startChapterNumber: Double
    let startSource: MangaChapterSource

    @Environment(\.dismiss) private var dismiss
    @State private var currentIndex: Int
    @State private var currentSource: MangaChapterSource
    @State private var pages: [String] = []
    @State private var isLoading = true
    @State private var loadError: String?

    init(mangaTitle: String, chapters: [(number: Double, sources: [MangaChapterSource])], startChapterNumber: Double, startSource: MangaChapterSource) {
        self.mangaTitle = mangaTitle
        self.chapters = chapters
        self.startChapterNumber = startChapterNumber
        self.startSource = startSource
        _currentIndex = State(initialValue: chapters.firstIndex { $0.number == startChapterNumber } ?? 0)
        _currentSource = State(initialValue: startSource)
    }

    private var currentNumber: Double {
        chapters.indices.contains(currentIndex) ? chapters[currentIndex].number : startChapterNumber
    }
    private var hasPrevious: Bool { currentIndex > 0 }
    private var hasNext: Bool { currentIndex < chapters.count - 1 }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                if isLoading {
                    ProgressView().tint(.white)
                } else if let loadError {
                    ContentUnavailableCompat(systemImage: "exclamationmark.triangle", title: "Errore", message: loadError)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(pages, id: \.self) { pageUrl in
                                AsyncImage(url: URL(string: pageUrl)) { phase in
                                    switch phase {
                                    case .success(let image):
                                        image.resizable().aspectRatio(contentMode: .fit).frame(maxWidth: .infinity)
                                    case .failure:
                                        Color.white.opacity(0.05)
                                            .frame(height: 200)
                                            .overlay(Image(systemName: "exclamationmark.triangle").foregroundStyle(.white.opacity(0.4)))
                                    default:
                                        Color.white.opacity(0.05)
                                            .frame(height: 400)
                                            .overlay(ProgressView().tint(.white))
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Capitolo \(formattedNumber(currentNumber))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Chiudi") { dismiss() }.foregroundStyle(.white)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 16) {
                        Button { goTo(currentIndex - 1) } label: {
                            Image(systemName: "chevron.left")
                        }
                        .disabled(!hasPrevious)

                        Button { goTo(currentIndex + 1) } label: {
                            Image(systemName: "chevron.right")
                        }
                        .disabled(!hasNext)
                    }
                    .foregroundStyle(.white)
                }
            }
        }
        .tint(.white)
        .preferredColorScheme(.dark)
        .task(id: currentIndex) { await loadPages() }
    }

    private func goTo(_ index: Int) {
        guard chapters.indices.contains(index) else { return }
        currentSource = chapters[index].sources.first ?? currentSource
        currentIndex = index
    }

    /// `@MainActor` so every `@State` write here is guaranteed on the main
    /// actor, not just incidentally true because fetchPages' own completion
    /// handler happens to call back on the main queue.
    @MainActor
    private func loadPages() async {
        isLoading = true
        loadError = nil

        let controller = MangaJSController()
        controller.loadScript(currentSource.service.jsScript)
        let result: [String] = await withCheckedContinuation { continuation in
            controller.fetchPages(chapterUrl: currentSource.href) { continuation.resume(returning: $0) }
        }

        if result.isEmpty {
            loadError = "Impossibile caricare le pagine di questo capitolo."
        } else {
            pages = result
        }
        isLoading = false
    }

    private func formattedNumber(_ number: Double) -> String {
        number.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(number)) : String(number)
    }
}
