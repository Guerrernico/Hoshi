//
//  AidokuModuleManager.swift
//  Hoshi
//
//  Install/activate/remove/search .aix manga & comics modules — the
//  counterpart to MangaServiceManager (JS-based modules), for sources that
//  need Aidoku's own AidokuRunner engine (a real WASM interpreter + HTML
//  parser) instead of the lightweight JS/JavaScriptCore one, e.g. sites
//  whose anti-scraping protection goes beyond what a plain HTTP request can
//  satisfy (cryptographically-signed requests, visual captchas — see
//  MangaFire, the reason this exists at all).
//
//  A .aix file is a zip archive (Payload/source.json + main.wasm + a couple
//  other files) — installing one means unzipping it under
//  Documents/AidokuSources/<key>/ and pointing AidokuRunner's own
//  `Source(url:)` at that directory, which parses source.json and loads
//  main.wasm itself. `kind` (manga vs. comic) has no equivalent in
//  AidokuRunner's own model, so it's tracked here alongside `isActive` in a
//  small separate JSON metadata file — same plain-file persistence
//  GingaLibraryManager already uses, no Core Data needed for something this
//  small.
//

import AidokuRunner
import Foundation
import ZIPFoundation

struct AidokuInstalledSource: Identifiable, Hashable, Sendable {
    var id: String { key }
    let key: String
    let name: String
    let kind: GingaModuleKind
    var isActive: Bool
}

@MainActor
final class AidokuModuleManager: ObservableObject {
    static let shared = AidokuModuleManager()

    @Published private(set) var installedSources: [AidokuInstalledSource] = []
    @Published var isInstalling = false
    @Published var installErrorMessage: String?

    private let sourcesDirectory: URL
    private let metadataFileURL: URL
    /// Constructing a `Source` re-parses source.json and re-instantiates the
    /// WASM module, so each installed source is loaded at most once per app
    /// run rather than per search/chapter/page call.
    private var loadedSourceCache: [String: AidokuRunner.Source] = [:]

    /// Every source's HTTP requests go through this instead of AidokuRunner's
    /// plain URLSession.shared default, so a site behind a Cloudflare
    /// challenge gets solved automatically and retried (and keeps the
    /// User-Agent its clearance cookie was earned under) — see
    /// CloudflareAwareNetwork.
    private static let interpreterConfig = InterpreterConfiguration(requestHandler: CloudflareAwareNetwork.requestHandler)

    private init() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        sourcesDirectory = documents.appendingPathComponent("AidokuSources", isDirectory: true)
        metadataFileURL = documents.appendingPathComponent("AidokuSourcesMetadata.json")
        try? FileManager.default.createDirectory(at: sourcesDirectory, withIntermediateDirectories: true)
        loadInstalledSources()
    }

    func activeSources(kind: GingaModuleKind) -> [AidokuInstalledSource] {
        installedSources.filter { $0.isActive && $0.kind == kind }
    }

    // MARK: - Install

    /// Installs a .aix file already on disk (e.g. picked via a system file
    /// importer) — handles the security-scoped access a file coming from
    /// outside the app's own sandbox needs.
    func installFromFile(url: URL, kind: GingaModuleKind) async {
        isInstalling = true
        installErrorMessage = nil
        defer { isInstalling = false }

        let didAccess = url.startAccessingSecurityScopedResource()
        defer { if didAccess { url.stopAccessingSecurityScopedResource() } }

        do {
            let data = try Data(contentsOf: url)
            try await install(aixData: data, kind: kind)
        } catch {
            installErrorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    func installFromURL(urlString: String, kind: GingaModuleKind) async {
        isInstalling = true
        installErrorMessage = nil
        defer { isInstalling = false }

        do {
            let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: trimmed) else { throw AidokuInstallError.invalidURL }
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw AidokuInstallError.downloadFailed
            }
            try await install(aixData: data, kind: kind)
        } catch {
            installErrorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func install(aixData data: Data, kind: GingaModuleKind) async throws {
        let fileManager = FileManager.default
        let workDir = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: workDir) }

        let tempZip = workDir.appendingPathComponent("module.aix")
        try data.write(to: tempZip)

        let extractedDir = workDir.appendingPathComponent("extracted", isDirectory: true)
        try fileManager.unzipItem(at: tempZip, to: extractedDir)

        let payloadDir = extractedDir.appendingPathComponent("Payload", isDirectory: true)
        guard fileManager.fileExists(atPath: payloadDir.path) else {
            throw AidokuInstallError.missingPayload
        }

        let sourceInfo: AidokuSourceInfoLite
        do {
            let infoData = try Data(contentsOf: payloadDir.appendingPathComponent("source.json"))
            sourceInfo = try JSONDecoder().decode(AidokuSourceInfoLite.self, from: infoData)
        } catch {
            throw AidokuInstallError.invalidManifest(error.localizedDescription)
        }

        let key = sourceInfo.info.id
        let finalDir = sourcesDirectory.appendingPathComponent(key, isDirectory: true)
        if fileManager.fileExists(atPath: finalDir.path) {
            try fileManager.removeItem(at: finalDir)
        }
        try fileManager.moveItem(at: payloadDir, to: finalDir)

        // Verify it actually loads before considering the install a success
        // — an install that "succeeds" but whose Source silently fails to
        // construct later would be a much more confusing failure mode.
        do {
            let source = try await AidokuRunner.Source(url: finalDir, interpreterConfig: Self.interpreterConfig)
            loadedSourceCache[key] = source
        } catch {
            try? fileManager.removeItem(at: finalDir)
            throw AidokuInstallError.sourceLoadFailed(error.localizedDescription)
        }

        var metadata = loadMetadataMap()
        metadata[key] = AidokuSourceMetadata(name: sourceInfo.info.name, kind: kind, isActive: metadata[key]?.isActive ?? false)
        saveMetadataMap(metadata)
        loadInstalledSources()
    }

    // MARK: - Manage

    func setActive(key: String, isActive: Bool) {
        var metadata = loadMetadataMap()
        guard var entry = metadata[key] else { return }
        entry.isActive = isActive
        metadata[key] = entry
        saveMetadataMap(metadata)
        loadInstalledSources()
    }

    func remove(key: String) {
        let dir = sourcesDirectory.appendingPathComponent(key, isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        loadedSourceCache.removeValue(forKey: key)
        var metadata = loadMetadataMap()
        metadata.removeValue(forKey: key)
        saveMetadataMap(metadata)
        loadInstalledSources()
    }

    func name(forKey key: String) -> String? {
        installedSources.first { $0.key == key }?.name
    }

    func loadedSource(for key: String) async throws -> AidokuRunner.Source {
        if let cached = loadedSourceCache[key] { return cached }
        let dir = sourcesDirectory.appendingPathComponent(key, isDirectory: true)
        let source = try await AidokuRunner.Source(url: dir, interpreterConfig: Self.interpreterConfig)
        loadedSourceCache[key] = source
        return source
    }

    /// The site a source scrapes (source.json's `info.url`, else the first
    /// of `info.urls`) — what a Cloudflare challenge has to be solved on.
    /// Read leniently with JSONSerialization rather than added to the
    /// Codable manifest struct below, so an unexpected shape here can never
    /// break installing a source.
    func siteURL(forKey key: String) -> URL? {
        let manifest = sourcesDirectory
            .appendingPathComponent(key, isDirectory: true)
            .appendingPathComponent("source.json")
        guard let data = try? Data(contentsOf: manifest),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let info = root["info"] as? [String: Any] else {
            return nil
        }
        if let single = info["url"] as? String, let url = URL(string: single) { return url }
        if let list = info["urls"] as? [String], let first = list.first, let url = URL(string: first) { return url }
        return nil
    }

    // MARK: - Search

    /// Mirrors MangaServiceManager.searchInActiveServices — same
    /// spinner-then-list shape, no progressive streaming.
    func searchInActiveSources(query: String, kind: GingaModuleKind) async -> [(source: AidokuInstalledSource, results: [AidokuRunner.Manga])] {
        let active = activeSources(kind: kind)
        guard !active.isEmpty else { return [] }

        var resultsMap: [String: [AidokuRunner.Manga]] = [:]
        await withTaskGroup(of: (String, [AidokuRunner.Manga]).self) { group in
            for entry in active {
                group.addTask {
                    do {
                        let source = try await self.loadedSource(for: entry.key)
                        let page = try await source.getSearchMangaList(query: query, page: 1, filters: [])
                        return (entry.key, page.entries)
                    } catch {
                        return (entry.key, [])
                    }
                }
            }
            for await (key, results) in group {
                resultsMap[key] = results
            }
        }
        return active.map { ($0, resultsMap[$0.key] ?? []) }
    }

    // MARK: - Persistence

    private func loadInstalledSources() {
        let metadata = loadMetadataMap()
        installedSources = metadata.map { key, meta in
            AidokuInstalledSource(key: key, name: meta.name, kind: meta.kind, isActive: meta.isActive)
        }.sorted { $0.name < $1.name }
    }

    private func loadMetadataMap() -> [String: AidokuSourceMetadata] {
        guard
            let data = try? Data(contentsOf: metadataFileURL),
            let map = try? JSONDecoder().decode([String: AidokuSourceMetadata].self, from: data)
        else {
            return [:]
        }
        return map
    }

    private func saveMetadataMap(_ map: [String: AidokuSourceMetadata]) {
        guard let data = try? JSONEncoder().encode(map) else { return }
        try? data.write(to: metadataFileURL, options: .atomic)
    }
}

private struct AidokuSourceMetadata: Codable {
    let name: String
    let kind: GingaModuleKind
    var isActive: Bool
}

private struct AidokuSourceInfoLite: Codable {
    struct Info: Codable {
        let id: String
        let name: String
    }
    let info: Info
}

enum AidokuInstallError: LocalizedError {
    case invalidURL
    case downloadFailed
    case missingPayload
    case invalidManifest(String)
    case sourceLoadFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "URL non valido."
        case .downloadFailed: return "Impossibile scaricare il file .aix."
        case .missingPayload: return "File .aix non valido: manca la cartella Payload."
        case .invalidManifest(let detail): return "source.json non valido: \(detail)"
        case .sourceLoadFailed(let detail): return "Impossibile caricare il modulo: \(detail)"
        }
    }
}
