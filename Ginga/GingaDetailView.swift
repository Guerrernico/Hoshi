//
//  GingaDetailView.swift
//  Hoshi
//
//  The manga/comics counterpart to Hoshi's own MediaDetailView — much
//  simpler by design (rudimentary-but-functional first pass): cover, title,
//  save to library (choose where, like anime/movies), and a chapter list.
//  Used for both manga and comics (see `kind`) — the only things that
//  actually differ between them are which modules get searched and which
//  library the save button offers, everything else is identical.
//
//  Unlike the anime side (TMDB gives a season/episode structure ahead of
//  time, independent of any module), AniList's own chapter count is
//  frequently null for anything still ongoing (One Piece included), and
//  Comic Vine doesn't give an issue count in a form this app reads either —
//  so instead of a two-step "abstract chapter list, then resolve a source
//  per tap", this searches every active module of the right kind for the
//  title up front and builds the chapter list directly from whichever
//  matched, merging by chapter number so a chapter more than one module has
//  shows a source picker instead of just picking one silently.
//

import AidokuRunner
import SwiftUI
import UIKit

/// A single chapter can come from either kind of module — a plain JS one
/// (MangaJSController, a URL string) or an Aidoku .aix one (AidokuRunner,
/// which needs the full Manga+Chapter objects back, not just a URL, to
/// fetch pages later).
enum MangaChapterOrigin {
    case js(service: MangaService, href: String)
    case aidoku(sourceKey: String, manga: AidokuRunner.Manga, chapter: AidokuRunner.Chapter)
    /// A chapter opened straight from DownloadedChaptersView — carries no
    /// live module reference at all, since MangaReaderView resolves a
    /// downloaded chapter's pages from disk by itemId/kind/chapterNumber
    /// before this is ever consulted (see its loadPages()). This is what
    /// lets a downloaded chapter keep working after its source module is
    /// deactivated or removed.
    case downloaded
}

struct MangaChapterSource: Identifiable {
    let id = UUID()
    let origin: MangaChapterOrigin
    /// Resolved once at creation time (searchModules() is already
    /// @MainActor) rather than as a computed property that would need to
    /// look an Aidoku source's name up from AidokuModuleManager (itself
    /// @MainActor) every time it's read — simpler than reasoning about
    /// actor isolation on a plain, non-isolated struct's getter.
    let sourceName: String
}

private struct MangaChapterEntry: Identifiable {
    let number: Double
    var sources: [MangaChapterSource]
    var id: Double { number }
}

struct GingaDetailView: View {
    let itemId: Int
    let title: String
    let coverURL: String?
    let statusText: String?
    let kind: GingaModuleKind

    @StateObject private var serviceManager = MangaServiceManager.shared
    @StateObject private var aidokuManager = AidokuModuleManager.shared
    @StateObject private var libraryManager = GingaLibraryManager.shared
    @StateObject private var readProgress = GingaReadProgressManager.shared
    @StateObject private var metadataCache = GingaMetadataCache.shared

    private var extraInfo: GingaExtraInfo? { metadataCache.info(itemId: itemId, kind: kind) }

    @State private var isSearching = true
    @State private var chapters: [MangaChapterEntry] = []
    @State private var pendingSourcePicker: MangaChapterEntry?
    @State private var readerTarget: MangaReaderTarget?
    @State private var showingAddToLibrary = false
    @State private var showingDownloadPicker = false

    /// Per-service breakdown of the last search — no active module found a
    /// match vs. a match was found but 0 chapters came back from it. Shown
    /// only when `chapters` ends up empty, since that's the only case where
    /// it isn't obvious which of those two happened (see chaptersSection) —
    /// there's no console access on an installed build, so this is the only
    /// way to tell which stage of a module actually broke.
    @State private var diagnosticInfo: String?

    /// Every active module's candidate titles from the last search, plus
    /// which one each is currently reading chapters from — what the
    /// "Titolo usato dai moduli" picker (GingaModuleTitlePicker.swift) shows.
    @State private var candidateGroups: [GingaModuleCandidateGroup] = []
    @State private var showingTitlePicker = false

    /// The cover as a page background (see GingaCoverTint/GingaCoverImageLayer
    /// below) — purely decorative, nothing else on the page reads these.
    @State private var coverImage: UIImage?
    @State private var coverTint: Color = HoshiPalette.accent

    /// What's actually sent to the modules — starts as `title` (AniList's/
    /// Comic Vine's own) but can be overridden, same idea as
    /// ModulesSearchResultsSheet's title editor on the anime side: the
    /// metadata source sometimes only has a title in a different language
    /// than what modules index under, so the displayed title and the actual
    /// search query need to be free to diverge.
    @State private var searchTitle: String
    @State private var showingTitleEditor = false
    @State private var titleEditorText = ""
    @State private var showFullSynopsis = false

    private var chapterWord: String { kind == .manga ? "Capitolo" : "Numero" }
    private var chaptersWord: String { kind == .manga ? "Capitoli" : "Numeri" }

    /// Cover size in `header` — kept as named constants since `coverHeight`
    /// is also the info column's own `minHeight` (see header's own comment
    /// on why those two have to match).
    private let coverWidth: CGFloat = 130
    private let coverHeight: CGFloat = 195

    init(itemId: Int, title: String, coverURL: String?, statusText: String?, kind: GingaModuleKind) {
        self.itemId = itemId
        self.title = title
        self.coverURL = coverURL
        self.statusText = statusText
        self.kind = kind
        _searchTitle = State(initialValue: title)
    }

    var body: some View {
        ZStack {
            // The color the cover fades into stays put behind everything; the
            // cover itself is a background of the scrolling content below, so
            // it scrolls away with the page the way MediaDetailView's does.
            GingaCoverTint(tint: coverTint, isActive: coverImage != nil)
                .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    synopsisSection
                    chaptersSection
                }
                .padding()
                .background(alignment: .top) {
                    GingaCoverImageLayer(image: coverImage)
                }
            }
            .scrollIndicators(.visible)
            .task(id: coverURL) { await loadCoverBackdrop() }
            // Attached here, to just the scroll view, rather than added onto
            // the long modifier chain below — that one is already close to
            // what the type checker will solve in reasonable time.
            .sheet(isPresented: $showingTitlePicker) {
                GingaModuleTitlePickerSheet(groups: candidateGroups, searchTitle: searchTitle) { group, candidate in
                    applyTitleChoice(group: group, candidate: candidate)
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .task { await searchModules() }
        .task { await metadataCache.load(itemId: itemId, kind: kind) }
        .confirmationDialog("Scegli la fonte", isPresented: isShowingSourcePicker, titleVisibility: .visible) {
            sourcePickerButtons
        }
        .fullScreenCover(item: $readerTarget) { target in
            MangaReaderView(itemId: itemId, kind: kind, mangaTitle: title, coverURL: coverURL, chapters: chapters.map { (number: $0.number, sources: $0.sources) }, startChapterNumber: target.chapterNumber, startSource: target.source)
        }
        .sheet(isPresented: $showingDownloadPicker) {
            GingaDownloadPickerSheet(itemId: itemId, kind: kind, mangaTitle: title, coverURL: coverURL, chapters: chapters.map { (number: $0.number, sources: $0.sources) })
        }
        .sheet(isPresented: $showingAddToLibrary) {
            GingaAddToLibrarySheet(
                item: GingaLibraryItem(id: itemId, title: title, coverURL: coverURL, totalChapters: chapters.map(\.number).max().map { Int($0) })
            )
        }
        .alert("Modifica titolo di ricerca", isPresented: $showingTitleEditor) {
            TextField("Titolo per la ricerca nei moduli", text: $titleEditorText)
            Button("Cerca") {
                let trimmed = titleEditorText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                searchTitle = trimmed
                Task { await searchModules() }
            }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("Usato solo per cercare nei moduli — utile se la fonte del titolo e i moduli usano lingue diverse.")
        }
        .tint(.white)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            AsyncImage(url: coverURL.flatMap(URL.init(string:))) { phase in
                if case .success(let image) = phase {
                    image.resizable().aspectRatio(contentMode: .fill)
                } else {
                    Rectangle()
                        .fill(Color.white.opacity(0.1))
                        .overlay(Image(systemName: kind == .manga ? "book" : "text.book.closed").foregroundStyle(.white.opacity(0.4)))
                }
            }
            .frame(width: coverWidth, height: coverHeight)
            .clipShape(RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 8) {
                Button {
                    titleEditorText = searchTitle
                    showingTitleEditor = true
                } label: {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.white)
                        Image(systemName: "pencil.circle")
                            .font(.subheadline)
                            .foregroundStyle(HoshiPalette.uiAccent)
                    }
                }
                .buttonStyle(.plain)

                if searchTitle != title {
                    Text("Ricerca moduli: \"\(searchTitle)\"")
                        .font(.caption2)
                        .foregroundStyle(HoshiPalette.uiAccent)
                }

                if let statusText {
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(.gray)
                }

                Button {
                    showingAddToLibrary = true
                } label: {
                    Label(
                        libraryManager.isSavedAnywhereAtAll(id: itemId) ? "Nella libreria" : "Aggiungi alla libreria",
                        systemImage: libraryManager.isSavedAnywhereAtAll(id: itemId) ? "checkmark.circle.fill" : "plus.circle"
                    )
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(libraryManager.isSavedAnywhereAtAll(id: itemId) ? .green : HoshiPalette.uiAccent)
                }
                .buttonStyle(.plain)

                infoDetailsBox

                // No Spacer here anymore — that pushed this row all the way
                // down to the cover's bottom edge, which read as too low.
                // It now just follows infoDetailsBox with the VStack's own
                // ordinary spacing; frame(minHeight: coverHeight,
                // alignment: .top) below still keeps the column at least as
                // tall as the cover, but with nothing flexible left inside
                // it, any slack lands as blank space after this row instead
                // of pulling it down to fill it.
                HStack(spacing: 8) {
                    continueReadingButtonCompact
                    downloadChaptersButton
                }
            }
            .frame(minHeight: coverHeight, alignment: .top)
        }
    }

    /// Author/year/status/tags — everything `extraInfo` carries except the
    /// synopsis (see synopsisSection below, kept as plain text on its own) —
    /// boxed the same way MediaDetailView's own "Dettagli" card is
    /// (`hoshiFrostedBackground()` + a rounded-rect clip), just around this
    /// section's existing content/formatting rather than DetailRow's
    /// label/value layout, which wouldn't fit this narrow a column anyway.
    ///
    /// Author gets its own line; year and ongoing/finished share the second
    /// one (`extraInfo.firstLineText`/`statusLineText` put the year on the
    /// author's line instead, which is what this deliberately doesn't use) —
    /// requested so a title with no author collapses to a single line here
    /// instead of always reserving two.
    @ViewBuilder
    private var infoDetailsBox: some View {
        let secondLine = [extraInfo?.yearRangeText, extraInfo?.statusLineText].compactMap { $0 }.joined(separator: " · ")

        if extraInfo?.author != nil || !secondLine.isEmpty || !(extraInfo?.tags ?? []).isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                if let author = extraInfo?.author {
                    Text(author)
                        .font(.caption)
                        .foregroundStyle(.gray)
                }
                if !secondLine.isEmpty {
                    Text(secondLine)
                        .font(.caption)
                        .foregroundStyle(.gray)
                }
                if let tags = extraInfo?.tags, !tags.isEmpty {
                    GingaTagsRow(tags: tags)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .hoshiFrostedBackground()
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }

    /// Same collapsed-to-a-few-lines/tap-to-expand idea as Hoshi's own
    /// MediaDetailView.synopsisSection, against the by-id synopsis
    /// GingaMetadataCache fetched (search results never carry one).
    @ViewBuilder
    private var synopsisSection: some View {
        if let synopsis = extraInfo?.synopsis, !synopsis.isEmpty {
            Text(showFullSynopsis ? synopsis : String(synopsis.prefix(200)) + (synopsis.count > 200 ? "…" : ""))
                .font(.body)
                .foregroundStyle(.white)
                .lineLimit(showFullSynopsis ? nil : 3)
                .fixedSize(horizontal: false, vertical: true)
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.3)) {
                        showFullSynopsis.toggle()
                    }
                }
        }
    }

    /// First chapter not yet marked read, ascending — or the very first
    /// chapter (`chapters` is already sorted ascending) if every one
    /// already is. Backs the "Continua/Inizia a leggere" button below.
    private var continueEntry: MangaChapterEntry? {
        chapters.first { !readProgress.isRead(itemId: itemId, chapterNumber: $0.number) } ?? chapters.first
    }

    private var hasReadAnyChapter: Bool {
        !(readProgress.readChapters[itemId] ?? []).isEmpty
    }

    @ViewBuilder
    private var continueReadingButtonCompact: some View {
        if let continueEntry {
            Button {
                selectChapter(continueEntry)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "play.fill")
                    // The invisible "Inizia a leggere" behind the real
                    // label reserves the width of the longer of the two
                    // strings, so the button doesn't shrink/grow when it
                    // swaps to "Riprendi" — ZStack's default centering then
                    // puts the shorter word in the middle of that reserved
                    // space instead of it just sitting flush left.
                    ZStack {
                        Text("Inizia a leggere").opacity(0).accessibilityHidden(true)
                        Text(hasReadAnyChapter ? "Riprendi" : "Inizia a leggere")
                    }
                    .fontWeight(.semibold)
                    .fixedSize()
                }
                .font(.subheadline)
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .hoshiFrostedBackground()
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .contextMenu { resetAllProgressButton }
        }
    }

    @ViewBuilder
    private var downloadChaptersButton: some View {
        if !chapters.isEmpty {
            Button {
                showingDownloadPicker = true
            } label: {
                Image(systemName: "arrow.down.circle")
                    .font(.title2)
                    .frame(width: 42, height: 42)
                    .hoshiFrostedBackground()
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var resetAllProgressButton: some View {
        Button(role: .destructive) {
            readProgress.resetAll(itemId: itemId)
        } label: {
            Label("Resetta tutti i progressi", systemImage: "arrow.counterclockwise")
        }
    }

    @ViewBuilder
    private var chaptersSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            moduleTitlesBlock
            chaptersContent
        }
    }

    /// Only worth showing when there's actually something to choose between
    /// (a module with several candidate titles) or nothing got picked at all
    /// — otherwise it's just noise above a chapter list that's already right.
    private var shouldOfferTitlePicker: Bool {
        candidateGroups.contains { $0.candidates.count > 1 || $0.selectedCandidate == nil }
    }

    @ViewBuilder
    private var moduleTitlesBlock: some View {
        if !isSearching && shouldOfferTitlePicker {
            Button {
                showingTitlePicker = true
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label("Titolo usato dai moduli", systemImage: "list.bullet.rectangle")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("Cambia")
                            .font(.caption.weight(.semibold))
                        Image(systemName: "chevron.right")
                            .font(.caption)
                    }
                    .foregroundStyle(HoshiPalette.uiAccent)

                    ForEach(candidateGroups) { group in
                        Text("\(group.moduleName): \(group.selectedCandidate?.title ?? "nessun titolo scelto")")
                            .font(.caption)
                            .foregroundStyle(group.selectedCandidate == nil ? Color.orange : Color.gray)
                            .lineLimit(1)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
        }
    }

    /// Persists the manual pick (or clears it, for "Automatico") and reruns
    /// the module search so the chapter list is rebuilt from that title.
    private func applyTitleChoice(group: GingaModuleCandidateGroup, candidate: GingaModuleCandidate?) {
        GingaModuleChoiceStore.shared.setChoice(candidate?.choice, kind: kind, itemId: itemId, moduleId: group.id)
        Task { await searchModules() }
    }

    /// Fetches the cover (already in URLSession's cache from the header's own
    /// AsyncImage) and derives the tint the page background fades into. Silent
    /// on any failure — the page just keeps its usual HoshiBackground.
    private func loadCoverBackdrop() async {
        guard let coverURL, let url = URL(string: coverURL),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let loaded = UIImage(data: data) else { return }

        let color = GingaCoverTint.darkTint(from: Color.ambientColor(from: loaded, prioritizeBottom: false))
        await MainActor.run {
            withAnimation(.easeIn(duration: 0.4)) {
                coverImage = loaded
                coverTint = color
            }
        }
    }

    @ViewBuilder
    private var chaptersContent: some View {
        if isSearching {
            HStack {
                Spacer()
                ProgressView("Ricerca fonti...").tint(.white).foregroundStyle(.white)
                Spacer()
            }
            .padding(.top, 24)
        } else if serviceManager.activeServices(kind: kind).isEmpty && aidokuManager.activeSources(kind: kind).isEmpty {
            ContentUnavailableCompat(
                systemImage: "square.stack.3d.up",
                title: "Nessun modulo attivo",
                message: "Vai su Moduli, nella sezione Scopri, per aggiungerne e attivarne uno."
            )
            .padding(.top, 24)
        } else if chapters.isEmpty {
            VStack(spacing: 8) {
                ContentUnavailableCompat(
                    systemImage: "questionmark.circle",
                    title: "Nessuna fonte trovata",
                    message: "Nessun modulo attivo ha trovato \"\(searchTitle)\"."
                )
                if let diagnosticInfo {
                    Text(diagnosticInfo)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.gray)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal)
                }
            }
            .padding(.top, 24)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Text(chaptersWord)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .padding(.bottom, 8)

                ForEach(chapters.reversed()) { entry in
                    let isRead = readProgress.isRead(itemId: itemId, chapterNumber: entry.number)
                    Button {
                        selectChapter(entry)
                    } label: {
                        HStack {
                            Text("\(chapterWord) \(formattedNumber(entry.number))")
                                .foregroundStyle(.white)
                            if entry.sources.count > 1 {
                                Text("\(entry.sources.count) fonti")
                                    .font(.caption2)
                                    .foregroundStyle(.gray)
                            }
                            Spacer()
                            if isRead {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(HoshiPalette.uiAccent)
                            }
                            Image(systemName: "chevron.right").foregroundStyle(.gray)
                        }
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                        .opacity(isRead ? 0.55 : 1)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if isRead {
                            Button {
                                readProgress.resetChapter(itemId: itemId, chapterNumber: entry.number)
                            } label: {
                                Label("Resetta i progressi", systemImage: "arrow.counterclockwise")
                            }
                        } else {
                            Button {
                                readProgress.markAsRead(itemId: itemId, chapterNumber: entry.number)
                            } label: {
                                Label("Segna come letto", systemImage: "checkmark.circle")
                            }
                        }
                        if entry.number != chapters.first?.number {
                            Button {
                                readProgress.markAllPrevious(itemId: itemId, chapterNumbers: chapters.map(\.number), before: entry.number)
                            } label: {
                                Label("Segna tutti i precedenti come letti", systemImage: "checkmark.circle.fill")
                            }
                        }
                    }

                    Divider().background(Color.white.opacity(0.1))
                }
            }
        }
    }

    private var isShowingSourcePicker: Binding<Bool> {
        Binding(get: { pendingSourcePicker != nil }, set: { if !$0 { pendingSourcePicker = nil } })
    }

    @ViewBuilder
    private var sourcePickerButtons: some View {
        if let pendingSourcePicker {
            ForEach(pendingSourcePicker.sources) { source in
                Button(source.sourceName) {
                    self.pendingSourcePicker = nil
                    readerTarget = MangaReaderTarget(chapterNumber: pendingSourcePicker.number, source: source)
                }
            }
        }
        Button("Annulla", role: .cancel) { pendingSourcePicker = nil }
    }

    private func selectChapter(_ entry: MangaChapterEntry) {
        if entry.sources.count == 1, let source = entry.sources.first {
            readerTarget = MangaReaderTarget(chapterNumber: entry.number, source: source)
        } else {
            pendingSourcePicker = entry
        }
    }

    private func formattedNumber(_ number: Double) -> String {
        number.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(number)) : String(number)
    }

    /// Searches every active module of `kind` for `searchTitle` (defaults to
    /// `title` — see the title-editor button in `header`), keeps each
    /// module's best match by similarity (no fixed quality bar — with
    /// usually just one or two modules active, a lenient floor beats
    /// silently finding nothing), then fetches that match's own chapter
    /// list and merges everything by chapter number. Also callable again
    /// after the title editor commits a new `searchTitle`, so it resets the
    /// previous results first rather than just appending to them.
    ///
    /// `@MainActor` so the `chapters`/`isSearching` writes at the end are
    /// guaranteed on the main actor regardless of which thread the group's
    /// tasks (or the completion-handler-driven continuations inside them)
    /// happened to resume on — those inner tasks still run concurrently
    /// off-main themselves, since `group.addTask` closures are independently
    /// scheduled `@Sendable` work, not isolated by this function's own actor.
    @MainActor
    private func searchModules() async {
        isSearching = true
        chapters = []
        diagnosticInfo = nil

        // Each search returns its own independent (diagnostic lines, merged
        // chapters) pair rather than writing into shared state — runs the
        // two module kinds concurrently via `async let` with no risk of one
        // racing the other, then combines the two results sequentially
        // below.
        async let jsResult = searchJSModules()
        async let aidokuResult = searchAidokuModules()
        let (jsLines, jsMerged, jsGroups) = await jsResult
        let (aidokuLines, aidokuMerged, aidokuGroups) = await aidokuResult

        var merged = jsMerged
        for (number, sources) in aidokuMerged {
            merged[number, default: []].append(contentsOf: sources)
        }

        let diagnosticLines = jsLines + aidokuLines
        diagnosticInfo = diagnosticLines.isEmpty ? nil : diagnosticLines.joined(separator: "\n")
        chapters = merged.map { MangaChapterEntry(number: $0.key, sources: $0.value) }.sorted { $0.number < $1.number }
        candidateGroups = jsGroups + aidokuGroups
        isSearching = false
    }

    /// JS-module search+chapters — unchanged from before Aidoku support was
    /// added, just returning what it found for the caller to merge instead
    /// of writing into `chapters` directly.
    private func searchJSModules() async -> ([String], [Double: [MangaChapterSource]], [GingaModuleCandidateGroup]) {
        var diagnosticLines: [String] = []
        var merged: [Double: [MangaChapterSource]] = [:]
        var groups: [GingaModuleCandidateGroup] = []

        let results = await serviceManager.searchInActiveServices(query: searchTitle, kind: kind)

        var matchedServices: [(service: MangaService, match: MangaSearchItem)] = []
        for (service, items) in results {
            let moduleId = service.id.uuidString
            let debugItem = items.first(where: { $0.title.hasPrefix("⚠️ DEBUG") })
            let realItems = items.filter { !$0.title.hasPrefix("⚠️ DEBUG") }

            // A manual pick (see GingaModuleTitlePicker.swift) always wins over
            // the automatic best match — even over a search that failed
            // outright, since the picked title's own URL is all chapter
            // fetching needs. Reuses the fresh search result for it when
            // there is one, otherwise the snapshot saved with the pick.
            if let saved = GingaModuleChoiceStore.shared.choice(kind: kind, itemId: itemId, moduleId: moduleId),
               let href = saved.jsHref {
                let pinned = realItems.first { $0.href == href }
                    ?? MangaSearchItem(title: saved.title, imageUrl: saved.imageURL ?? "", href: href)
                matchedServices.append((service, pinned))
                groups.append(jsCandidateGroup(service: service, items: realItems, selected: pinned, isPinned: true))
                continue
            }

            // A module can push one pseudo-result titled "⚠️ DEBUG: ..."
            // instead of an empty array when its own search request itself
            // failed or came back in an unexpected shape — surfaced
            // verbatim here rather than folded into "0 risultati", since
            // those are different bugs (see readcomicsonline.js's
            // searchResults for the convention).
            if let debugItem {
                diagnosticLines.append("\(service.metadata.sourceName): \(debugItem.title)")
                continue
            }
            guard let best = bestMatch(in: items) else {
                diagnosticLines.append("\(service.metadata.sourceName): \(items.count) risultati di ricerca, nessuna corrispondenza per \"\(searchTitle)\".")
                // Still offered to the picker, unfiltered — the automatic
                // threshold rejecting everything doesn't mean the user
                // can't recognise the right one by eye.
                groups.append(jsCandidateGroup(service: service, items: realItems, selected: nil, isPinned: false))
                continue
            }
            matchedServices.append((service, best))
            groups.append(jsCandidateGroup(service: service, items: realItems, selected: best, isPinned: false))
        }

        // Each task returns its own (service, match, chapters) triple rather
        // than mutating a shared dictionary — group.addTask closures run
        // concurrently, so merging (and diagnostic-line collection) happens
        // afterward, sequentially, in the `for await` loop below instead.
        var perServiceChapters: [(service: MangaService, chapters: [MangaChapterLink])] = []

        await withTaskGroup(of: (MangaService, MangaSearchItem, [MangaChapterLink]).self) { group in
            for (service, match) in matchedServices {
                group.addTask {
                    let controller = MangaJSController()
                    controller.loadScript(service.jsScript)
                    let list: [MangaChapterLink] = await withCheckedContinuation { continuation in
                        controller.fetchChapters(url: match.href) { continuation.resume(returning: $0) }
                    }
                    return (service, match, list)
                }
            }
            for await (service, match, list) in group {
                diagnosticLines.append("\(service.metadata.sourceName): trovato \"\(match.title)\" — \(list.count) capitoli estratti.")
                if !list.isEmpty {
                    perServiceChapters.append((service, list))
                }
            }
        }

        for (service, list) in perServiceChapters {
            for chapter in list {
                merged[chapter.number, default: []].append(
                    MangaChapterSource(origin: .js(service: service, href: chapter.href), sourceName: service.metadata.sourceName)
                )
            }
        }

        return (diagnosticLines, merged, groups)
    }

    private func jsCandidateGroup(service: MangaService, items: [MangaSearchItem], selected: MangaSearchItem?, isPinned: Bool) -> GingaModuleCandidateGroup {
        var candidates: [GingaModuleCandidate] = []
        var seen = Set<String>()
        for item in ([selected].compactMap { $0 } + items) where seen.insert(item.href).inserted {
            candidates.append(jsCandidate(item))
        }
        candidates.sort { $0.score > $1.score }
        return GingaModuleCandidateGroup(
            id: service.id.uuidString,
            moduleName: service.metadata.sourceName,
            candidates: candidates,
            selectedId: selected?.href,
            isPinned: isPinned
        )
    }

    private func jsCandidate(_ item: MangaSearchItem) -> GingaModuleCandidate {
        let image = item.imageUrl.isEmpty ? nil : item.imageUrl
        return GingaModuleCandidate(
            id: item.href,
            title: item.title,
            imageURL: image,
            detail: URL(string: item.href)?.path,
            score: AlgorithmManager.shared.calculateSimilarity(original: searchTitle, result: item.title),
            choice: GingaModuleChoice(title: item.title, imageURL: image, jsHref: item.href, aidokuManga: nil)
        )
    }

    /// Aidoku (.aix) module search+chapters — same shape as searchJSModules,
    /// but AidokuRunner's getMangaUpdate needs the full Manga object back
    /// (not just a URL) to later fetch pages, so each match is carried
    /// through whole rather than reduced to a href string.
    private func searchAidokuModules() async -> ([String], [Double: [MangaChapterSource]], [GingaModuleCandidateGroup]) {
        var diagnosticLines: [String] = []
        var merged: [Double: [MangaChapterSource]] = [:]
        var groups: [GingaModuleCandidateGroup] = []

        let results = await AidokuModuleManager.shared.searchInActiveSources(query: searchTitle, kind: kind)

        var matched: [(source: AidokuInstalledSource, manga: AidokuRunner.Manga)] = []
        for (source, items) in results {
            // Same manual-pick-wins rule as searchJSModules; the saved
            // snapshot is used when the pick isn't in this search's results.
            if let savedManga = GingaModuleChoiceStore.shared.choice(kind: kind, itemId: itemId, moduleId: source.key)?.aidokuManga {
                let pinned = items.first { $0.key == savedManga.key } ?? savedManga
                matched.append((source, pinned))
                groups.append(aidokuCandidateGroup(source: source, items: items, selected: pinned, isPinned: true))
                continue
            }
            guard let best = bestMatchAidoku(in: items) else {
                diagnosticLines.append("\(source.name): \(items.count) risultati di ricerca, nessuna corrispondenza per \"\(searchTitle)\".")
                groups.append(aidokuCandidateGroup(source: source, items: items, selected: nil, isPinned: false))
                continue
            }
            matched.append((source, best))
            groups.append(aidokuCandidateGroup(source: source, items: items, selected: best, isPinned: false))
        }

        await withTaskGroup(of: (AidokuInstalledSource, AidokuRunner.Manga, [AidokuRunner.Chapter])?.self) { group in
            for (source, manga) in matched {
                group.addTask {
                    do {
                        let runnerSource = try await AidokuModuleManager.shared.loadedSource(for: source.key)
                        let updated = try await runnerSource.getMangaUpdate(manga: manga, needsDetails: false, needsChapters: true)
                        return (source, manga, updated.chapters ?? [])
                    } catch {
                        return (source, manga, [])
                    }
                }
            }
            for await result in group {
                guard let (source, manga, chapterList) = result else { continue }
                diagnosticLines.append("\(source.name): trovato \"\(manga.title)\" — \(chapterList.count) capitoli estratti.")

                // Some sources (MangaFire included, per its own languages
                // list in source.json) host every chapter in several
                // languages — without filtering, one chapter number would
                // show up as several "sources" that are really just the
                // same chapter in Japanese, Spanish, etc. Only prefer
                // English when it's actually on offer alongside others —
                // a single-language, non-English source (Mangaworld, e.g.,
                // Italian-only) would otherwise have every one of its
                // chapters filtered out and show 0 results instead.
                let availableLanguages = Set(chapterList.compactMap(\.language))
                let languageFiltered: [AidokuRunner.Chapter]
                if availableLanguages.contains("en") && availableLanguages.count > 1 {
                    languageFiltered = chapterList.filter { $0.language == nil || $0.language == "en" }
                } else {
                    languageFiltered = chapterList
                }

                // The same chapter number can also appear more than once
                // within one language from different scanlation groups;
                // "official" entries are kept over others when both exist
                // for the same number, mirroring how Tachiyomi's own
                // MangaFire extension resolves this same ambiguity.
                let ordered = languageFiltered.sorted { lhs, rhs in
                    let lhsOfficial = lhs.scanlators?.contains { $0.caseInsensitiveCompare("official") == .orderedSame } ?? false
                    let rhsOfficial = rhs.scanlators?.contains { $0.caseInsensitiveCompare("official") == .orderedSame } ?? false
                    return lhsOfficial && !rhsOfficial
                }

                var seenNumbers = Set<Float>()
                for chapter in ordered {
                    guard let number = chapter.chapterNumber, number.isFinite else { continue }
                    guard !seenNumbers.contains(number) else { continue }
                    seenNumbers.insert(number)
                    merged[Double(number), default: []].append(
                        MangaChapterSource(origin: .aidoku(sourceKey: source.key, manga: manga, chapter: chapter), sourceName: source.name)
                    )
                }
            }
        }

        return (diagnosticLines, merged, groups)
    }

    private func aidokuCandidateGroup(source: AidokuInstalledSource, items: [AidokuRunner.Manga], selected: AidokuRunner.Manga?, isPinned: Bool) -> GingaModuleCandidateGroup {
        var candidates: [GingaModuleCandidate] = []
        var seen = Set<String>()
        for manga in ([selected].compactMap { $0 } + items) where seen.insert(manga.key).inserted {
            candidates.append(
                GingaModuleCandidate(
                    id: manga.key,
                    title: manga.title,
                    imageURL: manga.cover,
                    detail: manga.authors?.first,
                    score: AlgorithmManager.shared.calculateSimilarity(original: searchTitle, result: manga.title),
                    choice: GingaModuleChoice(title: manga.title, imageURL: manga.cover, jsHref: nil, aidokuManga: manga)
                )
            )
        }
        candidates.sort { $0.score > $1.score }
        return GingaModuleCandidateGroup(
            id: source.key,
            moduleName: source.name,
            candidates: candidates,
            selectedId: selected?.key,
            isPinned: isPinned
        )
    }

    private func bestMatch(in items: [MangaSearchItem]) -> MangaSearchItem? {
        items.map { (item: $0, score: AlgorithmManager.shared.calculateSimilarity(original: searchTitle, result: $0.title)) }
            .filter { $0.score >= 0.3 }
            .max { $0.score < $1.score }?
            .item
    }

    private func bestMatchAidoku(in items: [AidokuRunner.Manga]) -> AidokuRunner.Manga? {
        items.map { (item: $0, score: AlgorithmManager.shared.calculateSimilarity(original: searchTitle, result: $0.title)) }
            .filter { $0.score >= 0.3 }
            .max { $0.score < $1.score }?
            .item
    }
}

// MARK: - Cover background
//
// Purely decorative, in the spirit of MediaDetailView's backdrop: the title's
// cover, dimmed and faded out toward a color taken from the cover itself
// (Color.ambientColor(from:), which tints that page's whole screen too). Two
// layers, because they behave differently: GingaCoverTint is the fixed
// color behind everything, while GingaCoverImageLayer is a background of the
// scrolling content so the cover scrolls away with the page. Nothing about
// the page's own layout depends on either, and until the cover has loaded
// (or if it never does) the page just shows the usual HoshiBackground.
//
// Kept deliberately quiet so it never fights the text on top: the image is
// low-opacity with an extra dark layer over it (manga covers are often
// mostly white, which at even modest opacity would wash out white text), and
// the tint is capped to a dark brightness for the same reason —
// ambientColor(from:) was tuned for photographic backdrops and comes out
// light on a pale cover.

private struct GingaCoverTint: View {
    let tint: Color
    let isActive: Bool

    var body: some View {
        ZStack {
            HoshiBackground()

            if isActive {
                tint.opacity(0.88)
                    .transition(.opacity)
            }
        }
    }

    /// Caps `color` to a dark brightness while keeping its hue. A near-grey
    /// result (a black-and-white or mostly-white cover has no meaningful hue
    /// to keep) falls back to the app's own purple instead of an arbitrary
    /// tint.
    static func darkTint(from color: Color) -> Color {
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        var alpha: CGFloat = 0
        guard UIColor(color).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha),
              saturation >= 0.1 else {
            return HoshiPalette.accent
        }
        return Color(
            hue: Double(hue),
            saturation: Double(min(max(saturation, 0.35), 0.85)),
            brightness: Double(min(brightness, 0.34))
        )
    }
}

private struct GingaCoverImageLayer: View {
    let image: UIImage?

    private let imageHeight: CGFloat = 440
    private let imageOpacity: Double = 0.4

    /// How far above the scrolling content's own top edge the image reaches,
    /// so it runs up under the status bar and navigation bar to the very top
    /// of the screen (the content itself starts below them). The window's top
    /// inset plus a navigation bar's height — deliberately a little generous,
    /// since anything that lands above the screen edge is simply off-screen.
    private var topExtension: CGFloat {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }
        return (window?.safeAreaInsets.top ?? 0) + 50
    }

    var body: some View {
        if let image {
            let extra = topExtension
            Color.clear
                .frame(height: imageHeight + extra)
                .overlay(
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                )
                .clipped()
                .overlay(Color.black.opacity(0.25))
                .opacity(imageOpacity)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0.0),
                            .init(color: .black, location: 0.3),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .offset(y: -extra)
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }
}

struct MangaReaderTarget: Identifiable {
    let id = UUID()
    let chapterNumber: Double
    let source: MangaChapterSource
}
