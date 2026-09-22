//
//  MangaReaderView.swift
//  Hoshi
//
//  The chapter reader — a vertical scroll of full-width page images (via
//  ZoomableScrollView, a real UIScrollView under the hood so pinch-to-zoom
//  anchors at the pinch point and panning/scrolling both keep working
//  while zoomed in — see that file's own header for why plain SwiftUI
//  can't do this), prev/next chapter buttons in the toolbar, read-progress
//  tracking (GingaReadProgressManager), and a transient "Pagina X di Y"
//  counter (see PagePositionPreferenceKey) that appears briefly whenever
//  the page changes. The scroll-position "dash" on the trailing edge is
//  just UIScrollView's own native indicator (shown by default).
//

import AidokuRunner
import SwiftUI
import UIKit

/// A page to display — just a URL for a JS module (no special headers ever
/// needed there), but an Aidoku (.aix) one can require extra HTTP headers
/// to actually load (a Referer/token the CDN checks for) via its own
/// PageContent.url's `context` dictionary. SwiftUI's plain AsyncImage can't
/// send custom headers at all, which is exactly why MangaFire pages were
/// loading their URLs fine but failing on every single image — this and
/// PageImageView below replace it with one that can.
struct MangaPageRef: Identifiable, Hashable {
    let urlString: String
    let headers: [String: String]
    /// Set only for an Aidoku-origin page — some sources (`features.
    /// providesImageRequests`) need to build/sign the actual image
    /// request themselves (a token beyond a static header, refreshed per
    /// request) rather than the app just attaching `headers` to a plain
    /// one; this is how the image loader knows which loaded Source to ask.
    let aidokuSourceKey: String?
    /// Set when this exact page was already downloaded (MangaDownloadManager)
    /// — the reader/prefetch read straight from disk instead of resolving
    /// or fetching anything over the network, which is the whole point of
    /// having downloaded it.
    var localFileURL: URL?

    init(urlString: String, headers: [String: String], aidokuSourceKey: String?, localFileURL: URL? = nil) {
        self.urlString = urlString
        self.headers = headers
        self.aidokuSourceKey = aidokuSourceKey
        self.localFileURL = localFileURL
    }

    var id: String { localFileURL?.path ?? urlString }
}

/// Builds the request to actually fetch a page's image with — asks the
/// owning Aidoku source to build/sign it itself when it declares that
/// capability, since a static header isn't always enough (MangaFire's own
/// request-signing scheme is why this exists at all); falls back to a
/// plain request carrying just `page.headers` otherwise, which is all a JS
/// module's page (or an Aidoku one without this feature) ever needs. Not
/// `private` — MangaDownloadManager reuses it verbatim so a downloaded
/// page is fetched with the exact same (possibly-signed) request the
/// reader itself would have used.
func buildPageRequest(for page: MangaPageRef) async -> URLRequest? {
    guard let request = await basePageRequest(for: page) else { return nil }
    // A page image can live on the same Cloudflare-protected host the source
    // itself scrapes — its clearance cookie is only honored for the UA it
    // was earned under, and is sent explicitly rather than trusted to
    // URLSession's own cookie matching. The same preparation every Aidoku
    // source request gets (see CloudflareRequestPreparer), and what
    // Aidoku's own getModifiedImageRequest does for images.
    return await CloudflareRequestPreparer.prepare(request)
}

private func basePageRequest(for page: MangaPageRef) async -> URLRequest? {
    if let sourceKey = page.aidokuSourceKey,
       let source = try? await AidokuModuleManager.shared.loadedSource(for: sourceKey),
       source.features.providesImageRequests,
       let signed = try? await source.getImageRequest(url: page.urlString, context: page.headers.isEmpty ? nil : page.headers) {
        return signed
    }
    guard let url = URL(string: page.urlString) else { return nil }
    var request = URLRequest(url: url)
    for (key, value) in page.headers { request.setValue(value, forHTTPHeaderField: key) }
    return request
}

/// Each page reports its own top-edge Y position (in .global/screen
/// coordinates — see MangaReaderView.readerTopY for why) here — merged
/// into one `[pageIndex: minY]` dictionary MangaReaderView reads via
/// `.onPreferenceChange` to figure out which page is currently at the top
/// of the screen. `reduce` just keeps whichever value comes later — every
/// page reports its own unique index as a key, so entries never actually
/// collide.
private struct PagePositionPreferenceKey: PreferenceKey {
    static var defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// Each page's own rendered height — used only to restore a bookmarked
/// page (see MangaReaderView.applyPendingBookmarkRestore), which needs to
/// compute an absolute target scroll offset (the summed height of every
/// page before it) rather than relying on re-reading a page's on-screen
/// position after each programmatic scroll adjustment, the way
/// PagePositionPreferenceKey does for the page counter. A page's own size
/// doesn't depend on where the scroll view's content offset currently is,
/// unlike its position — which is what made that approach unreliable here
/// (an earlier version scrolled based on it and drifted to a consistently
/// wrong page instead of converging).
private struct PageHeightPreferenceKey: PreferenceKey {
    static var defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue()) { _, new in new }
    }
}

struct MangaReaderView: View {
    /// AniList/Comic Vine id of the title being read — the key
    /// GingaReadProgressManager marks completed chapters under, same one
    /// GingaLibraryItem already uses.
    let itemId: Int
    /// Needed alongside itemId to look a chapter up in MangaDownloadManager
    /// (manga and comics ids aren't drawn from the same namespace).
    let kind: GingaModuleKind
    let mangaTitle: String
    /// Only needed for the Bookmark button's own snapshot (see
    /// GingaReadProgressManager.setBookmark) — nil is fine anywhere that
    /// doesn't have one handy (DownloadedChaptersView), a bookmark just
    /// renders without a cover in that case.
    let coverURL: String?
    /// Every chapter known for this title, ascending by number, each with
    /// every module that had it — same shape GingaDetailView built its list
    /// from, so prev/next here doesn't need to re-search anything.
    let chapters: [(number: Double, sources: [MangaChapterSource])]
    let startChapterNumber: Double
    let startSource: MangaChapterSource

    @Environment(\.dismiss) private var dismiss
    @StateObject private var readProgress = GingaReadProgressManager.shared
    @StateObject private var downloadManager = MangaDownloadManager.shared
    @State private var currentIndex: Int
    @State private var currentSource: MangaChapterSource
    @State private var pages: [MangaPageRef] = []
    @State private var isLoading = true
    @State private var loadError: String?

    /// Which page (index into `pages`) is currently at the top of the
    /// screen — drives both the scroll-position dash and the transient
    /// page-counter, fed by each page's own frame reported through
    /// PagePositionPreferenceKey below.
    @State private var currentPageIndex = 0
    @State private var showingPageCounter = false
    @State private var hidePageCounterTask: Task<Void, Never>?
    /// The reader's own top edge in screen (.global) coordinates, measured
    /// once from outside ZoomableScrollView. Named coordinate spaces
    /// (`.coordinateSpace(name:)`) can't be used for this instead: a
    /// UIHostingController hosted inside a UIScrollView (see
    /// ZoomableScrollView) is its own separate SwiftUI root, so a
    /// coordinate space tagged from outside it can't be resolved by
    /// GeometryReaders inside it, and one tagged *inside* it (e.g. on the
    /// page VStack itself) would be anchored to content that scrolls
    /// along with the pages — their relative position to it would never
    /// change no matter how far you scroll, since the actual scrolling
    /// happens externally via the UIScrollView's contentOffset, invisible
    /// to the hosted content's own layout math. `.global` coordinates
    /// don't have that problem (resolved from real on-screen UIKit
    /// frames, not a SwiftUI-tree-relative mechanism), so each page's
    /// global position minus this gives the same "distance from the top
    /// of the reader" this was always meant to measure.
    @State private var readerTopY: CGFloat = 0

    /// Flipped to true whenever a new chapter loads (see loadPages()) so
    /// ZoomableScrollView snaps back to 1x — otherwise the same zoom
    /// level would carry over into a chapter you haven't zoomed in on
    /// yourself, since the underlying UIScrollView's zoomScale isn't
    /// SwiftUI @State and wouldn't reset just because `pages` did.
    @State private var shouldResetZoom = false

    /// Set right after a chapter's pages load when it has a bookmark to
    /// restore (see GingaReadProgressManager.consumeBookmark) — the target
    /// page index to scroll to. Page heights are still settling in as
    /// images load right after opening (each starts at a placeholder
    /// height until its real image arrives, shifting everything below it),
    /// so the exact offset isn't known up front; applyPendingBookmarkRestore
    /// recomputes it from PageHeightPreferenceKey's own reports every time
    /// they improve, for as long as bookmarkRestoreDeadline hasn't passed —
    /// a wall-clock budget, since a burst of near-simultaneous preference
    /// updates (common right as several images finish loading together)
    /// can fire this many times in quick succession.
    @State private var pendingBookmarkPageIndex: Int?
    @State private var scrollToOffsetY: CGFloat?
    @State private var bookmarkRestoreDeadline: Date?

    init(itemId: Int, kind: GingaModuleKind, mangaTitle: String, coverURL: String? = nil, chapters: [(number: Double, sources: [MangaChapterSource])], startChapterNumber: Double, startSource: MangaChapterSource) {
        self.itemId = itemId
        self.kind = kind
        self.mangaTitle = mangaTitle
        self.coverURL = coverURL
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
                    ZoomableScrollView(resetZoom: $shouldResetZoom, scrollToOffsetY: $scrollToOffsetY) {
                        VStack(spacing: 0) {
                            ForEach(Array(pages.enumerated()), id: \.element.id) { index, page in
                                PageImageView(page: page)
                                    .background(
                                        GeometryReader { pageGeometry in
                                            Color.clear
                                                .preference(
                                                    key: PagePositionPreferenceKey.self,
                                                    value: [index: pageGeometry.frame(in: .global).minY]
                                                )
                                                .preference(
                                                    key: PageHeightPreferenceKey.self,
                                                    value: [index: pageGeometry.size.height]
                                                )
                                        }
                                    )
                            }
                        }
                        .onPreferenceChange(PagePositionPreferenceKey.self) { positions in
                            updateCurrentPage(from: positions)
                        }
                        .onPreferenceChange(PageHeightPreferenceKey.self) { heights in
                            applyPendingBookmarkRestore(from: heights)
                        }
                    }
                    .background(
                        GeometryReader { readerGeometry in
                            Color.clear.onAppear {
                                readerTopY = readerGeometry.frame(in: .global).minY
                            }
                        }
                    )
                    // Without this, ZoomableScrollView's own laid-out frame
                    // (not just the black Color behind it) stopped short of
                    // the true bottom edge to avoid the safe area — since
                    // page images are usually light-colored and fill that
                    // frame exactly, the plain black gap below it read as a
                    // distinct bar rather than blending into the background.
                    .ignoresSafeArea()

                    pageCounterOverlay
                }
            }
            .navigationTitle("Capitolo \(formattedNumber(currentNumber))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    HStack(spacing: 12) {
                        Button("Chiudi") { dismiss() }

                        Rectangle()
                            .fill(Color.white.opacity(0.3))
                            .frame(width: 1, height: 20)

                        // Saves the current page and closes — the next
                        // time this exact chapter opens it resumes there
                        // once (see GingaReadProgressManager's own
                        // consumeBookmark), not on every future open.
                        Button {
                            readProgress.setBookmark(itemId: itemId, kind: kind, title: mangaTitle, coverURL: coverURL, chapterNumber: currentNumber, page: currentPageIndex)
                            dismiss()
                        } label: {
                            Image(systemName: "bookmark")
                        }
                        .padding(.trailing, 6)
                    }
                    .foregroundStyle(.white)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 16) {
                        Button { goTo(currentIndex - 1) } label: {
                            Image(systemName: "chevron.left")
                        }
                        .disabled(!hasPrevious)

                        Button { goToNext() } label: {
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
        .onDisappear { hidePageCounterTask?.cancel() }
    }

    private func goTo(_ index: Int) {
        guard chapters.indices.contains(index) else { return }
        currentSource = chapters[index].sources.first ?? currentSource
        currentIndex = index
    }

    /// The toolbar's own "next chapter" button — unlike just scrolling to
    /// the last page (see the ForEach's onAppear above), jumping ahead
    /// with this counts the chapter being left as read even if its last
    /// page was never actually reached, same as skipping to the next
    /// episode would on the video side.
    private func goToNext() {
        readProgress.markAsRead(itemId: itemId, chapterNumber: currentNumber)
        goTo(currentIndex + 1)
    }

    /// `@MainActor` so every `@State` write here is guaranteed on the main
    /// actor, not just incidentally true because fetchPages' own completion
    /// handler happens to call back on the main queue.
    @MainActor
    private func loadPages() async {
        isLoading = true
        loadError = nil
        currentPageIndex = 0
        hidePageCounterTask?.cancel()
        showingPageCounter = false
        shouldResetZoom = true
        pendingBookmarkPageIndex = nil
        bookmarkRestoreDeadline = nil

        // Opening a chapter that's already marked read resets it right
        // away — the mark only reapplies once the last page is actually
        // reached again (see the ForEach's onAppear below), so leaving
        // early during a re-read doesn't leave a stale "read" status.
        if readProgress.isRead(itemId: itemId, chapterNumber: currentNumber) {
            readProgress.resetChapter(itemId: itemId, chapterNumber: currentNumber)
        }

        // A completed download is read straight from disk regardless of
        // which module/source it originally came from — the whole point
        // of downloading a chapter is not needing the network (or even an
        // active module) to reopen it later.
        if let downloadItem = downloadManager.item(itemId: itemId, kind: kind, chapterNumber: currentNumber),
           let localURLs = downloadManager.localPageURLs(for: downloadItem) {
            pages = localURLs.map { MangaPageRef(urlString: $0.path, headers: [:], aidokuSourceKey: nil, localFileURL: $0) }
            applyBookmarkIfNeeded()
            isLoading = false
            return
        }

        let result: [MangaPageRef]
        var aidokuDiagnostic: String?
        switch currentSource.origin {
        case .downloaded:
            // Only reachable if the files above went missing between the
            // check and here (deleted from Settings mid-read, say) — there
            // is deliberately no live-module fallback for a downloaded
            // chapter, since not depending on one is the entire point.
            result = []
            aidokuDiagnostic = "I file scaricati per questo capitolo non sono più disponibili."
        case .js(let service, let href):
            let controller = MangaJSController()
            controller.loadScript(service.jsScript)
            let urls: [String] = await withCheckedContinuation { continuation in
                controller.fetchPages(chapterUrl: href) { continuation.resume(returning: $0) }
            }
            result = urls.map { MangaPageRef(urlString: $0, headers: [:], aidokuSourceKey: nil) }
        case .aidoku(let sourceKey, let manga, let chapter):
            // Only the .url page-content case is handled — a source that
            // returns .text/.image/.zipFile pages instead (client-side
            // composited images, embedded text, etc.) would come back
            // empty here rather than actually rendering those. There's no
            // console access on an installed build, so a thrown error or
            // an unsupported content type is surfaced directly instead of
            // just silently showing 0 pages either way — those are
            // different bugs. The `context` dictionary a .url page can
            // carry (extra HTTP headers, e.g. a Referer the CDN checks
            // for) is kept and sent with every request for that page,
            // including the prefetch warm-up below — without it, the page
            // URLs come back fine but every single image fails to load.
            do {
                let runnerSource = try await AidokuModuleManager.shared.loadedSource(for: sourceKey)
                let pageList = try await runnerSource.getPageList(manga: manga, chapter: chapter)
                result = pageList.compactMap { page -> MangaPageRef? in
                    if case .url(let url, let context) = page.content {
                        return MangaPageRef(urlString: url.absoluteString, headers: context ?? [:], aidokuSourceKey: sourceKey)
                    }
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
            applyBookmarkIfNeeded()
            prefetchPages(result)
        }
        isLoading = false
    }

    /// Consumes this chapter's bookmark (if any) right as its pages
    /// become known — see GingaReadProgressManager.consumeBookmark for why
    /// this only ever fires once per Bookmark tap rather than on every
    /// future open. Gives the restore a fixed 3-second wall-clock budget
    /// (see applyPendingBookmarkRestore for why a fixed attempt count
    /// isn't used instead).
    private func applyBookmarkIfNeeded() {
        guard let bookmarkedPage = readProgress.consumeBookmark(itemId: itemId, chapterNumber: currentNumber),
              pages.indices.contains(bookmarkedPage) else { return }
        pendingBookmarkPageIndex = bookmarkedPage
        bookmarkRestoreDeadline = Date().addingTimeInterval(3)
    }

    /// Recomputes the bookmarked page's target scroll offset — the summed
    /// height of every page before it — from whatever PageHeightPreferenceKey
    /// currently knows, and re-sets ZoomableScrollView's absolute
    /// scrollToOffsetY to it. Called every time that preference changes
    /// (a page's placeholder height being replaced by its real image's,
    /// most commonly) while a restore is pending. An earlier version
    /// instead re-read the target's own on-screen *position* after each
    /// programmatic scroll and nudged by the observed delta — but that
    /// position didn't reliably reflect the scroll adjustments this same
    /// mechanism had just made (UIScrollView content offset changes
    /// triggered from outside SwiftUI's own scroll machinery don't
    /// dependably re-trigger a fresh GeometryReader read the way genuine
    /// user scrolling does), so each correction compounded on a stale
    /// reading instead of converging — drifting to a consistently wrong
    /// page rather than the bookmarked one. Heights don't have that
    /// problem: a page's own size doesn't depend on the current scroll
    /// offset at all, and setting an *absolute* target every time (not a
    /// relative nudge) means a stale or repeated call just re-applies the
    /// same correct value instead of accumulating error.
    private func applyPendingBookmarkRestore(from heights: [Int: CGFloat]) {
        guard let targetIndex = pendingBookmarkPageIndex, let deadline = bookmarkRestoreDeadline else { return }
        guard Date() < deadline else {
            pendingBookmarkPageIndex = nil
            bookmarkRestoreDeadline = nil
            return
        }
        guard targetIndex > 0 else {
            // First page — nothing before it to sum, no scrolling needed.
            pendingBookmarkPageIndex = nil
            bookmarkRestoreDeadline = nil
            return
        }
        let knownHeightsBeforeTarget = (0..<targetIndex).compactMap { heights[$0] }
        // Only proceed once every preceding page has reported some height
        // (even a placeholder one) — a partial sum would put the target
        // well short of where it actually belongs.
        guard knownHeightsBeforeTarget.count == targetIndex else { return }
        scrollToOffsetY = knownHeightsBeforeTarget.reduce(0, +)
    }

    /// A page's image only starts downloading once it's about to scroll
    /// into view, so every page felt like waiting on its own fresh request.
    /// Warms the shared URLCache (already configured app-wide, see
    /// TMDBService.configureSharedImageCache) for the whole chapter up
    /// front, a handful of pages at a time, so by the time the reader
    /// actually needs one it's usually already downloaded — PageImageView
    /// still does the real display/decoding, this just gets the bytes in
    /// place early. Not scoped to `@MainActor`: purely a background cache
    /// warm-up, touches no view state.
    private nonisolated func prefetchPages(_ pages: [MangaPageRef]) {
        Task.detached(priority: .utility) {
            await withTaskGroup(of: Void.self) { group in
                var iterator = pages.makeIterator()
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

    private static func prefetch(_ page: MangaPageRef) async {
        guard page.localFileURL == nil else { return }
        guard let request = await buildPageRequest(for: page) else { return }
        _ = try? await URLSession.shared.data(for: request)
    }

    private func formattedNumber(_ number: Double) -> String {
        number.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(number)) : String(number)
    }

    /// The page whose top has scrolled to (or just above) the top of the
    /// screen is treated as "current" — a small positive tolerance so page
    /// 0 still counts before any scrolling happens, and so the switch
    /// feels like it happens right as a page reaches the top rather than
    /// only once it's scrolled fully past.
    private func updateCurrentPage(from positions: [Int: CGFloat]) {
        let tolerance: CGFloat = 80
        // `positions` are in .global (screen) coordinates — subtracting
        // the reader's own top edge turns them back into "distance from
        // the top of the reader", same meaning the tolerance check below
        // always assumed.
        let relative = positions.mapValues { $0 - readerTopY }
        guard let newIndex = relative.filter({ $0.value <= tolerance }).max(by: { $0.value < $1.value })?.key,
              newIndex != currentPageIndex else { return }
        currentPageIndex = newIndex

        // The chapter counts as "finished" once its second-to-last page
        // has scrolled to the top of the screen, not just its very last
        // one — per request, so a chapter you've all but finished (one
        // page left, often just an end-of-chapter credits/ad panel
        // anyway) still counts if you leave from there. This used to be
        // an .onAppear on the last page, back when LazyVStack made
        // .onAppear an accurate "scrolled into view" signal; a plain
        // VStack (needed for ZoomableScrollView, see its own header)
        // instantiates every page immediately regardless of scroll
        // position, so .onAppear would fire for the last page right as
        // the chapter opens instead. This scroll-position tracking
        // (already needed for the page counter) is accurate either way —
        // except while a bookmark restore is actively jumping the scroll
        // position around (see applyPendingBookmarkRestore), which can
        // report wildly-off transient positions before it settles;
        // skipping the read-mark during that window is what a bookmarked
        // chapter's own restore was getting wrongly credited as "finished".
        if pendingBookmarkPageIndex == nil, newIndex >= pages.count - 2 {
            readProgress.markAsRead(itemId: itemId, chapterNumber: currentNumber)
        }

        hidePageCounterTask?.cancel()
        withAnimation(.easeInOut(duration: 0.15)) { showingPageCounter = true }
        hidePageCounterTask = Task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.3)) { showingPageCounter = false }
        }
    }

    /// "Pagina X di Y" — appears for a moment every time `currentPageIndex`
    /// changes (see updateCurrentPage) and fades back out, same idea as a
    /// video player's transient seek HUD.
    @ViewBuilder
    private var pageCounterOverlay: some View {
        if showingPageCounter, pages.indices.contains(currentPageIndex) {
            VStack {
                Spacer()
                Text("Pagina \(currentPageIndex + 1) di \(pages.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 24)
            }
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }
}

/// AsyncImage-alike that can send custom HTTP headers with the image
/// request — needed for a page whose CDN requires them (see MangaPageRef).
/// Shares the same app-wide URLCache AsyncImage itself uses, so a page
/// already warmed by prefetchPages above loads instantly here too.
private struct PageImageView: View {
    let page: MangaPageRef

    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity)
            } else if failed {
                Color.white.opacity(0.05)
                    .frame(height: 200)
                    .overlay(Image(systemName: "exclamationmark.triangle").foregroundStyle(.white.opacity(0.4)))
            } else {
                Color.white.opacity(0.05)
                    .frame(height: 400)
                    .overlay(ProgressView().tint(.white))
                    .task { await load() }
            }
        }
    }

    private func load() async {
        if let localFileURL = page.localFileURL {
            if let data = try? Data(contentsOf: localFileURL), let loaded = UIImage(data: data) {
                image = loaded
            } else {
                failed = true
            }
            return
        }
        guard let request = await buildPageRequest(for: page) else {
            failed = true
            return
        }
        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            if let loaded = UIImage(data: data) {
                image = loaded
            } else {
                failed = true
            }
        } catch {
            failed = true
        }
    }
}
