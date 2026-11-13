//
//  MangaServiceManager.swift
//  Hoshi
//
//  Install/activate/remove manga modules and fan a search out across every
//  active one — mirrors Hoshi/Modules/ServiceManager.swift, trimmed down: no
//  bulk "update all" or manual reordering. The settings editor (reads/writes
//  a module's own `// Settings start ... // Settings end` block, same as the
//  video side's ServiceSettingsView) is ported in full, just against
//  MangaService/MangaServiceStore instead — see getServiceSettings below.
//  Just what the manga read pipeline actually needs otherwise.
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

    private enum SettingsMarker {
        static let start = "// Settings start"
        static let end = "// Settings end"
    }

    private static let settingRegex = try! NSRegularExpression(pattern: #"const\s+(\w+)\s*=\s*([^;]+);"#)
    private static let commentRegex = try! NSRegularExpression(pattern: #"//\s*(.+)$"#)

    private init() {
        loadServices()
    }

    var activeServices: [MangaService] { services.filter(\.isActive) }

    /// Active modules opted into the manual "controlla aggiornamenti" check.
    var notificationEnabledServices: [MangaService] {
        services.filter { $0.isActive && $0.notificationsEnabled }
    }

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

    func setNotificationsEnabled(_ service: MangaService, enabled: Bool) {
        guard let entity = MangaServiceStore.shared.getEntities().first(where: { $0.id == service.id }) else { return }
        entity.notificationsEnabled = enabled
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

    // MARK: - Per-module settings

    func getServiceSettings(_ service: MangaService) -> [ServiceSetting] {
        parseSettingsFromJS(service.jsScript)
    }

    func updateServiceSettings(_ service: MangaService, settings: [ServiceSetting]) -> Bool {
        let jsScript = updateSettingsInJS(service.jsScript, with: settings)
        guard let entity = MangaServiceStore.shared.getEntities().first(where: { $0.id == service.id }) else { return false }
        entity.jsScript = jsScript
        MangaServiceStore.shared.save()
        loadServices()
        return true
    }

    private func parseSettingsFromJS(_ jsContent: String) -> [ServiceSetting] {
        let lines = jsContent.components(separatedBy: .newlines)
        var settings: [ServiceSetting] = []
        var inSettingsSection = false

        for line in lines {
            let trimmedLine = line.trimmingCharacters(in: .whitespaces)

            if trimmedLine.contains(SettingsMarker.start) {
                inSettingsSection = true
                continue
            } else if trimmedLine.contains(SettingsMarker.end) {
                break
            }

            if inSettingsSection && trimmedLine.hasPrefix("const "),
               let setting = parseSettingLine(trimmedLine) {
                settings.append(setting)
            }
        }

        return settings
    }

    private func parseSettingLine(_ line: String) -> ServiceSetting? {
        let range = NSRange(location: 0, length: line.utf16.count)

        guard let match = Self.settingRegex.firstMatch(in: line, range: range),
              let keyRange = Range(match.range(at: 1), in: line),
              let valueRange = Range(match.range(at: 2), in: line) else {
            return nil
        }

        let key = String(line[keyRange])
        let valueString = String(line[valueRange]).trimmingCharacters(in: .whitespaces)

        let rawComment = Self.commentRegex.firstMatch(in: line, range: range).flatMap { match in
            Range(match.range(at: 1), in: line).map { String(line[$0]) }
        }

        var comment: String? = nil
        var options: [String]? = nil
        if let rc = rawComment {
            if let start = rc.firstIndex(of: "["), let end = rc.firstIndex(of: "]"), end > start {
                let optsSub = rc[rc.index(after: start)..<end]
                let rawOpts = optsSub.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                let cleaned = rawOpts.map { opt -> String in
                    var s = opt.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let first = s.first, let last = s.last,
                       "\"'“”‘’".contains(first), "\"'“”‘’".contains(last) {
                        s = String(s[s.index(after: s.startIndex)..<s.index(before: s.endIndex)])
                    }
                    return s
                }.filter { !$0.isEmpty }

                if !cleaned.isEmpty {
                    options = cleaned
                }

                var temp = rc
                temp.removeSubrange(start...end)
                let trimmed = temp.trimmingCharacters(in: .whitespacesAndNewlines)
                comment = trimmed.isEmpty ? nil : trimmed
            } else {
                comment = rc.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        let (type, cleanValue) = determineSettingType(from: valueString)

        return ServiceSetting(key: key, value: cleanValue, type: type, comment: comment, options: options)
    }

    private func determineSettingType(from valueString: String) -> (ServiceSetting.SettingType, String) {
        func stripQuotes(_ s: String) -> String {
            var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.count >= 2, let first = t.first, let last = t.last,
               "\"'“”‘’".contains(first), "\"'“”‘’".contains(last) {
                t = String(t[t.index(after: t.startIndex)..<t.index(before: t.endIndex)])
            }
            return t
        }

        let trimmed = valueString.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = trimmed.first, let last = trimmed.last, "\"'“”‘’".contains(first) && "\"'“”‘’".contains(last) {
            return (.string, stripQuotes(trimmed))
        } else if valueString.lowercased() == "true" || valueString.lowercased() == "false" {
            return (.bool, valueString.lowercased())
        } else if valueString.contains(".") {
            return (.float, valueString)
        } else if Int(valueString) != nil {
            return (.int, valueString)
        } else {
            return (.string, stripQuotes(valueString))
        }
    }

    private func updateSettingsInJS(_ jsContent: String, with settings: [ServiceSetting]) -> String {
        var lines = jsContent.components(separatedBy: .newlines)
        let settingsMap = Dictionary(uniqueKeysWithValues: settings.map { ($0.key, $0) })

        var inSettingsSection = false

        for (index, line) in lines.enumerated() {
            let trimmedLine = line.trimmingCharacters(in: .whitespaces)

            if trimmedLine.contains(SettingsMarker.start) {
                inSettingsSection = true
                continue
            } else if trimmedLine.contains(SettingsMarker.end) {
                break
            }

            if inSettingsSection && trimmedLine.hasPrefix("const ") {
                let range = NSRange(location: 0, length: trimmedLine.utf16.count)

                if let match = Self.settingRegex.firstMatch(in: trimmedLine, range: range),
                   let keyRange = Range(match.range(at: 1), in: trimmedLine) {
                    let key = String(trimmedLine[keyRange])

                    if let setting = settingsMap[key] {
                        let formattedValue = formatSettingValue(setting)

                        var commentParts: [String] = []
                        if let c = setting.comment, !c.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            commentParts.append(c)
                        }
                        if let opts = setting.options, !opts.isEmpty {
                            let optsEscaped = opts.map { "\"\($0)\"" }.joined(separator: ", ")
                            commentParts.append("[\(optsEscaped)]")
                        }

                        let commentPart = commentParts.isEmpty ? "" : " // " + commentParts.joined(separator: " ")
                        let leadingWhitespace = String(line.prefix(while: \.isWhitespace))
                        lines[index] = "\(leadingWhitespace)const \(setting.key) = \(formattedValue);\(commentPart)"
                    }
                }
            }
        }

        return lines.joined(separator: "\n")
    }

    private func formatSettingValue(_ setting: ServiceSetting) -> String {
        switch setting.type {
        case .string:
            return "\"\(setting.value)\""
        case .bool, .int, .float:
            return setting.value
        }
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
