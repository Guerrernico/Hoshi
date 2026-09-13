//
//  BackupManager.swift
//  Hoshi
//
//  Bundles the library, watch progress, and installed modules into a single
//  JSON file — exported/imported from the same menu as module management
//  (see ModulesManagementView), since that's the one place already dedicated
//  to "the stuff that makes Hoshi yours" rather than raw media.
//
//  Deliberately NOT included: downloaded video files, or even their
//  metadata. The files themselves are far too large to travel in a JSON
//  file someone AirDrops or emails to themselves, and a metadata-only entry
//  with no matching file on disk is worse than useless — DownloadManager
//  already treats a missing file as "not actually downloaded," so restoring
//  those entries would just leave the Scaricati list showing dead rows.
//

import Foundation

struct HoshiBackup: Codable {
    var formatVersion: Int = 1
    var createdAt: Date = Date()
    var library: LibraryData
    var progress: ProgressData
    var services: [Service]
}

enum BackupError: LocalizedError {
    case encodingFailed
    case decodingFailed

    var errorDescription: String? {
        switch self {
        case .encodingFailed: return "Impossibile creare il file di backup."
        case .decodingFailed: return "Il file selezionato non è un backup di Hoshi valido."
        }
    }
}

@MainActor
enum BackupManager {
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmm"
        return formatter
    }()

    /// Builds a fresh backup and writes it to a new file in the temp
    /// directory (iOS reclaims that on its own — no cleanup needed here),
    /// ready to hand to a ShareLink.
    static func exportToTemporaryFile() throws -> URL {
        let backup = HoshiBackup(
            library: LibraryManager.shared.data,
            progress: ProgressManager.shared.snapshot(),
            services: ServiceManager.shared.services
        )
        guard let data = try? JSONEncoder().encode(backup) else { throw BackupError.encodingFailed }

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Hoshi-Backup-\(dateFormatter.string(from: Date()))")
            .appendingPathExtension("json")
        try data.write(to: url, options: .atomic)
        return url
    }

    /// Restores a previously-exported backup: wholesale-replaces the current
    /// library and watch progress, and adds/updates every module it lists
    /// (an existing module with the same id is updated in place, matching
    /// ServiceStore's own upsert behavior — nothing already installed is
    /// ever removed by an import).
    static func importBackup(from url: URL) throws {
        let data = try Data(contentsOf: url)
        guard let backup = try? JSONDecoder().decode(HoshiBackup.self, from: data) else {
            throw BackupError.decodingFailed
        }

        LibraryManager.shared.restore(backup.library)
        ProgressManager.shared.restore(backup.progress)

        for service in backup.services {
            guard let metadataData = try? JSONEncoder().encode(service.metadata),
                  let metadataString = String(data: metadataData, encoding: .utf8) else { continue }
            ServiceStore.shared.storeService(
                id: service.id,
                url: service.url,
                jsonMetadata: metadataString,
                jsScript: service.jsScript,
                isActive: service.isActive
            )
        }
        ServiceManager.shared.services = ServiceStore.shared.getServices()
    }
}
