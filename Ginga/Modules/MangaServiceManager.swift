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

import CryptoKit
import Foundation

@MainActor
final class MangaServiceManager: ObservableObject {
    static let shared = MangaServiceManager()

    @Published var services: [MangaService] = []
    @Published var isDownloading = false
    @Published var downloadMessage = ""

    private static let hasBootstrappedKey = "hasBootstrappedMangaFeaturedModules"
    private static let searchTimeoutNanoseconds: UInt64 = 20_000_000_000

    private init() {
        loadServices()
        bootstrapFeaturedModulesIfNeeded()
    }

    var activeServices: [MangaService] { services.filter(\.isActive) }

    /// Installs the bundled Mangaworld module (see MangaFeaturedModules.swift)
    /// once, ever, per device — same idea as the video side's own bootstrap.
    private func bootstrapFeaturedModulesIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: Self.hasBootstrappedKey) else { return }
        UserDefaults.standard.set(true, forKey: Self.hasBootstrappedKey)
        Task {
            for metadata in MangaFeaturedModules.all {
                await addFeaturedModule(metadata)
            }
        }
    }

    func downloadService(from jsonURL: String) async {
        isDownloading = true
        downloadMessage = "Download in corso..."
        defer { isDownloading = false; downloadMessage = "" }

        do {
            guard let url = URL(string: jsonURL) else { throw MangaServiceError.invalidURL }
            let (metadataData, metadataResponse) = try await URLSession.shared.data(from: url)
            guard (metadataResponse as? HTTPURLResponse)?.statusCode == 200 else { throw MangaServiceError.downloadFailed }
            let metadata = try JSONDecoder().decode(MangaServiceMetadata.self, from: metadataData)

            let jsContent = try await downloadScript(from: metadata.scriptUrl)
            MangaServiceStore.shared.storeService(
                id: serviceUUID(for: metadata),
                url: jsonURL,
                jsonMetadata: String(data: try JSONEncoder().encode(metadata), encoding: .utf8) ?? "",
                jsScript: jsContent,
                isActive: false
            )
            loadServices()
        } catch {
            Logger.shared.log("Failed to download manga service: \(error.localizedDescription)", type: "MangaServiceManager")
        }
    }

    func addFeaturedModule(_ metadata: MangaServiceMetadata) async {
        do {
            let jsContent = try await downloadScript(from: metadata.scriptUrl)
            MangaServiceStore.shared.storeService(
                id: serviceUUID(for: metadata),
                url: "bundled://\(metadata.sourceName)",
                jsonMetadata: String(data: try JSONEncoder().encode(metadata), encoding: .utf8) ?? "",
                jsScript: jsContent,
                isActive: false
            )
            loadServices()
        } catch {
            Logger.shared.log("Failed to add featured manga module: \(error.localizedDescription)", type: "MangaServiceManager")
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

    /// Searches every active module for `query`, waits for all of them, and
    /// returns each one's results alongside it — no progressive per-module
    /// streaming, this is a "spinner then a list" UI's worth of complexity.
    func searchInActiveServices(query: String) async -> [(service: MangaService, results: [MangaSearchItem])] {
        let activeList = activeServices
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
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw MangaServiceError.scriptDownloadFailed }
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
    case invalidURL, invalidScriptURL, downloadFailed, scriptDownloadFailed, invalidScriptContent

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "URL non valido."
        case .invalidScriptURL: return "URL dello script non valido nel manifesto."
        case .downloadFailed: return "Impossibile scaricare il manifesto del modulo."
        case .scriptDownloadFailed: return "Impossibile scaricare lo script del modulo."
        case .invalidScriptContent: return "Contenuto dello script non valido."
        }
    }
}
