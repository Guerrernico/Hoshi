//
//  BackupManager.swift
//  Hoshi
//
//  Bundles the library, watch progress, and installed modules into a single
//  JSON file — exported/imported from the same menu as module management
//  (see ModulesManagementView), since that's the one place already dedicated
//  to "the stuff that makes Hoshi yours" rather than raw media. Also covers
//  Ginga's own manga/comics library, read progress, and JS modules (all
//  optional fields, so a pre-Ginga backup still decodes fine) — one shared
//  file either module screen can export/import, rather than two separate
//  backups, since the user asked specifically not to need two.
//
//  Deliberately NOT included: downloaded video files or manga chapters, or
//  even their metadata. The files themselves are far too large to travel in
//  a JSON file someone AirDrops or emails to themselves, and a metadata-only
//  entry with no matching file on disk is worse than useless — both
//  DownloadManager and MangaDownloadManager already treat a missing file as
//  "not actually downloaded," so restoring those entries would just leave
//  the downloads list showing dead rows. Aidoku (.aix) modules are excluded
//  for the same reason (their unzipped Payload directory is a real file on
//  disk, not just metadata) plus a second one: AidokuModuleManager doesn't
//  keep the URL a module was installed from (a Files-imported one may never
//  have had one), so there'd be nothing to reinstall it from even if its
//  metadata alone were backed up.
//

import Foundation

struct HoshiBackup: Codable {
    var formatVersion: Int = 1
    var createdAt: Date = Date()
    var library: LibraryData
    var progress: ProgressData
    var services: [Service]
    var gingaLibrary: GingaLibraryData?
    var gingaReadProgress: [Int: Set<Double>]?
    var gingaServices: [MangaService]?
    /// Optional for the same reason as the Ginga fields — a backup from before
    /// tier lists existed has nothing to restore here.
    var tierLists: TierListStore?
    /// Same reasoning again — a backup from before manual season splits
    /// existed has nothing to restore here.
    var customSeasonSplits: [String: [CustomSeasonSplit]]?
    /// Same reasoning again — a backup from before the manual "controlla
    /// aggiornamenti" check existed has nothing to restore here. The two
    /// `notificationsEnabled` opt-in flags themselves travel for free as
    /// part of `library`/`gingaLibrary` and `services`/`gingaServices`
    /// above; these two only cover UpdatesWatchManager/
    /// GingaUpdatesWatchManager's own "last known number" state.
    var updatesWatch: [String: Double]?
    var gingaUpdatesWatch: [String: Double]?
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
            services: ServiceManager.shared.services,
            gingaLibrary: GingaLibraryManager.shared.data,
            gingaReadProgress: GingaReadProgressManager.shared.readChapters,
            gingaServices: MangaServiceManager.shared.services,
            tierLists: TierListManager.shared.store,
            customSeasonSplits: CustomSeasonManager.shared.allSplits,
            updatesWatch: UpdatesWatchManager.shared.lastKnownNumbers,
            gingaUpdatesWatch: GingaUpdatesWatchManager.shared.lastKnownNumbers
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
                isActive: service.isActive,
                notificationsEnabled: service.notificationsEnabled
            )
        }
        ServiceManager.shared.services = ServiceStore.shared.getServices()

        // All optional — a backup exported before Ginga had a backup at
        // all (or one made when the manga library was simply empty) just
        // skips these rather than wiping out data restoring nothing.
        if let gingaLibrary = backup.gingaLibrary {
            GingaLibraryManager.shared.restore(gingaLibrary)
        }
        if let gingaReadProgress = backup.gingaReadProgress {
            GingaReadProgressManager.shared.restore(gingaReadProgress)
        }
        if let gingaServices = backup.gingaServices {
            for service in gingaServices {
                guard let metadataData = try? JSONEncoder().encode(service.metadata),
                      let metadataString = String(data: metadataData, encoding: .utf8) else { continue }
                MangaServiceStore.shared.storeService(
                    id: service.id,
                    url: service.url,
                    jsonMetadata: metadataString,
                    jsScript: service.jsScript,
                    isActive: service.isActive,
                    notificationsEnabled: service.notificationsEnabled
                )
            }
            MangaServiceManager.shared.services = MangaServiceStore.shared.getServices()
        }
        if let tierLists = backup.tierLists {
            TierListManager.shared.restore(tierLists)
        }
        if let customSeasonSplits = backup.customSeasonSplits {
            CustomSeasonManager.shared.restore(customSeasonSplits)
        }
        if let updatesWatch = backup.updatesWatch {
            UpdatesWatchManager.shared.restore(updatesWatch)
        }
        if let gingaUpdatesWatch = backup.gingaUpdatesWatch {
            GingaUpdatesWatchManager.shared.restore(gingaUpdatesWatch)
        }
    }
}
