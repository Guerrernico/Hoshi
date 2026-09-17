//
//  MangaServiceManager.swift
//  Hoshi
//
//  Install/activate/remove manga modules and fan a search out across every
//  active one — mirrors Hoshi/Modules/ServiceManager.swift, trimmed down:
//  no per-module settings editor (the video side ported the logic but never
//  built UI for it either), no bulk "update all" or manual reordering. Just
//  what the manga read pipeline actually needs.
//
//  Deliberately no bundled/auto-installed module, unlike the video side's
//  three featured ones — Mangaworld's own module.json + script live as
//  plain files in the Moduli/ folder (same two-file shape as every other
//  module there), installed the same way any external module is: paste its
//  manifest URL in with the + button. Nothing here special-cases it.
//

import CryptoKit
import Foundation

@MainActor
final class MangaServiceManager: ObservableObject {
    static let shared = MangaServiceManager()

    @Published var services: [MangaService] = []
    @Published var isDownloading = false
    @Published var downloadMessage = ""
    /// Set whenever downloadService(from:) fails — Logger.shared.log is
    /// #if DEBUG-only, so without this an install failure was completely
    /// silent in a build installed outside Xcode: the alert just closed and
    /// nothing happened, no way to tell why.
    @Published var downloadErrorMessage: String?

    private static let searchTimeoutNanoseconds: UInt64 = 20_000_000_000

    private init() {
        loadServices()
    }

    var activeServices: [MangaService] { services.filter(\.isActive) }

    /// Active modules tagged for `kind` — Manga's own detail screen only
    /// ever wants to search manga modules against a comic module (and vice
    /// versa), even once both kinds of module are commonly installed
    /// together.
    func activeServices(kind: GingaModuleKind) -> [MangaService] {
        activeServices.filter { $0.metadata.moduleKind == kind }
    }

    func downloadService(from jsonURL: String) async {
        isDownloading = true
        downloadMessage = "Download in corso..."
        downloadErrorMessage = nil
        defer { isDownloading = false; downloadMessage = "" }

        do {
            let trimmedURL = jsonURL.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: trimmedURL) else { throw MangaServiceError.invalidURL }

            let (metadataData, metadataResponse) = try await URLSession.shared.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData))
            guard let httpResponse = metadataResponse as? HTTPURLResponse else {
                throw MangaServiceError.downloadFailed
            }
            guard (200...299).contains(httpResponse.statusCode) else {
                throw MangaServiceError.downloadFailedStatus(httpResponse.statusCode)
            }

            let metadata: MangaServiceMetadata
            do {
                metadata = try JSONDecoder().decode(MangaServiceMetadata.self, from: metadataData)
            } catch {
                throw MangaServiceError.invalidManifest(error.localizedDescription)
            }

            let jsContent = try await downloadScript(from: metadata.scriptUrl)
            MangaServiceStore.shared.storeService(
                id: serviceUUID(for: metadata),
                url: trimmedURL,
                jsonMetadata: String(data: try JSONEncoder().encode(metadata), encoding: .utf8) ?? "",
                jsScript: jsContent,
                isActive: false
            )
            loadServices()
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            Logger.shared.log("Failed to download manga service: \(message)", type: "MangaServiceManager")
            downloadErrorMessage = message
        }
    }

    func removeService(_ service: MangaService) {
        MangaServiceStore.shared.remove(service)
        loadServices()
    }

    func setServiceState(_ service: MangaService, isActive: Bool) {
        guard let entity = MangaServiceStore.shared.getEntities().first(where: { $0.id == service.id }) else { return }
        entity.isActive = isActive
        MangaServiceStore.shared.save()
        loadServices()
    }

    /// Searches every active module of `kind` for `query`, waits for all of
    /// them, and returns each one's results alongside it — no progressive
    /// per-module streaming, this is a "spinner then a list" UI's worth of
    /// complexity.
    func searchInActiveServices(query: String, kind: GingaModuleKind) async -> [(service: MangaService, results: [MangaSearchItem])] {
        let activeList = activeServices(kind: kind)
        guard !activeList.isEmpty else { return [] }

        var resultsMap: [UUID: [MangaSearchItem]] = [:]
        await withTaskGroup(of: (UUID, [MangaSearchItem]).self) { group in
            for service in activeList {
                group.addTask {
                    let found = await self.withTimeout(nanoseconds: Self.searchTimeoutNanoseconds) {
                        await self.search(service: service, query: query)
                    } ?? []
                    return (service.id, found)
                }
            }
            for await (id, results) in group {
                resultsMap[id] = results
            }
        }

        return activeList.map { ($0, resultsMap[$0.id] ?? []) }
    }

    private func search(service: MangaService, query: String) async -> [MangaSearchItem] {
        let controller = MangaJSController()
        controller.loadScript(service.jsScript)
        return await withCheckedContinuation { continuation in
            controller.fetchSearchResults(keyword: query) { results in
                continuation.resume(returning: results)
            }
        }
    }

    private func loadServices() {
        services = MangaServiceStore.shared.getServices()
    }

    private func downloadScript(from urlString: String) async throws -> String {
        guard let url = URL(string: urlString) else { throw MangaServiceError.invalidScriptURL }
        // Ignores URLCache.shared entirely — a raw.githubusercontent.com 404
        // ships its own short Expires header, so a transient CDN edge miss
        // right after a module's files are pushed could otherwise get cached
        // on-device and keep failing on retry for up to a few minutes even
        // after the file is reachable again everywhere else.
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData))
        guard let httpResponse = response as? HTTPURLResponse else { throw MangaServiceError.scriptDownloadFailed(nil) }
        guard (200...299).contains(httpResponse.statusCode) else {
            throw MangaServiceError.scriptDownloadFailed(httpResponse.statusCode)
        }
        guard let content = String(data: data, encoding: .utf8) else { throw MangaServiceError.invalidScriptContent }
        return content
    }

    private func serviceUUID(for metadata: MangaServiceMetadata) -> UUID {
        let identifier = "\(metadata.sourceName)_\(metadata.author.name)_\(metadata.version)"
        let hash = Data(identifier.utf8)
        let digest = SHA256.hash(data: hash).compactMap { String(format: "%02x", $0) }.joined()
        let uuidString = String(digest.prefix(32))
        let formatted = "\(uuidString.prefix(8))-\(uuidString.dropFirst(8).prefix(4))-\(uuidString.dropFirst(12).prefix(4))-\(uuidString.dropFirst(16).prefix(4))-\(uuidString.dropFirst(20).prefix(12))"
        return UUID(uuidString: formatted) ?? UUID()
    }

    private func withTimeout<T: Sendable>(nanoseconds: UInt64, operation: @escaping @Sendable () async -> T) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask { await operation() }
            group.addTask {
                try? await Task.sleep(nanoseconds: nanoseconds)
                return nil
            }
            let result = await group.next() ?? nil
            group.cancelAll()
            return result
        }
    }
}

enum MangaServiceError: LocalizedError {
    case invalidURL
    case invalidScriptURL
    case downloadFailed
    case downloadFailedStatus(Int)
    case invalidManifest(String)
    case scriptDownloadFailed(Int?)
    case invalidScriptContent

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "URL non valido."
        case .invalidScriptURL: return "URL dello script non valido nel manifesto."
        case .downloadFailed: return "Impossibile scaricare il manifesto del modulo."
        case .downloadFailedStatus(let code): return "Il manifesto ha risposto con codice \(code)."
        case .invalidManifest(let detail): return "Manifesto del modulo non valido: \(detail)"
        case .scriptDownloadFailed(let code):
            if let code { return "Lo script del modulo ha risposto con codice \(code)." }
            return "Impossibile scaricare lo script del modulo."
        case .invalidScriptContent: return "Contenuto dello script non valido."
        }
    }
}
