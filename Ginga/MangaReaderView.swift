//
//  MangaReaderView.swift
//  Hoshi
//
//  The chapter reader — deliberately bare for this first pass (per request):
//  a plain vertical scroll of full-width page images, prev/next chapter
//  buttons in the toolbar. No zoom, no page counter, no reading-progress
//  tracking yet.
//

import AidokuRunner
import SwiftUI

struct MangaReaderView: View {
    let mangaTitle: String
    /// Every chapter known for this title, ascending by number, each with
    /// every module that had it — same shape GingaDetailView built its list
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

        let result: [String]
        var aidokuDiagnostic: String?
        switch currentSource.origin {
        case .js(let service, let href):
            let controller = MangaJSController()
            controller.loadScript(service.jsScript)
            result = await withCheckedContinuation { continuation in
                controller.fetchPages(chapterUrl: href) { continuation.resume(returning: $0) }
            }
        case .aidoku(let sourceKey, let manga, let chapter):
            // Only the .url page-content case is handled — a source that
            // returns .text/.image/.zipFile pages instead (client-side
            // composited images, embedded text, etc.) would come back
            // empty here rather than actually rendering those. There's no
            // console access on an installed build, so a thrown error or
            // an unsupported content type is surfaced directly instead of
            // just silently showing 0 pages either way — those are
            // different bugs.
            do {
                let runnerSource = try await AidokuModuleManager.shared.loadedSource(for: sourceKey)
                let pageList = try await runnerSource.getPageList(manga: manga, chapter: chapter)
                result = pageList.compactMap { page in
                    if case .url(let url, _) = page.content { return url.absoluteString }
                    return nil
                }
                if pageList.isEmpty {
                    aidokuDiagnostic = "Il modulo ha restituito 0 pagine per questo capitolo."
                } else if result.isEmpty {
                    aidokuDiagnostic = "Il modulo ha restituito \(pageList.count) pagine ma in un formato non ancora supportato (solo URL diretti)."
                }
            } catch {
                result = []
                aidokuDiagnostic = "Errore dal modulo .aix: \(error.localizedDescription)"
            }
        }

        if result.isEmpty {
            loadError = aidokuDiagnostic ?? "Impossibile caricare le pagine di questo capitolo."
        } else {
            pages = result
            prefetchPages(result)
        }
        isLoading = false
    }

    /// AsyncImage only starts downloading a page once it's about to scroll
    /// into view, so every page felt like waiting on its own fresh request.
    /// Warms the shared URLCache (already configured app-wide, see
    /// TMDBService.configureSharedImageCache) for the whole chapter up
    /// front, a handful of pages at a time, so by the time the reader
    /// actually needs one it's usually already downloaded — AsyncImage
    /// still does the real display/decoding, this just gets the bytes in
    /// place early. Not scoped to `@MainActor`: purely a background cache
    /// warm-up, touches no view state.
    private nonisolated func prefetchPages(_ urls: [String]) {
        Task.detached(priority: .utility) {
            await withTaskGroup(of: Void.self) { group in
                var iterator = urls.makeIterator()
                // Bounded concurrency — downloading all ~15-20 pages at once
                // would fight the pages actually on screen for bandwidth.
                for _ in 0..<4 {
                    guard let next = iterator.next() else { break }
                    group.addTask { await Self.prefetch(next) }
                }
                while await group.next() != nil {
                    if let next = iterator.next() {
                        group.addTask { await Self.prefetch(next) }
                    }
                }
            }
        }
    }

    private static func prefetch(_ urlString: String) async {
        guard let url = URL(string: urlString) else { return }
        _ = try? await URLSession.shared.data(from: url)
    }

    private func formattedNumber(_ number: Double) -> String {
        number.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(number)) : String(number)
    }
}
