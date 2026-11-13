//
//  MangaServicesEntity.swift
//  Hoshi
//
//  Manga module manifest shape + its Core Data-backed entity — mirrors
//  Hoshi/Modules/ServicesEntity.swift, trimmed to what a manga module
//  actually needs (no streamType/quality/softsub/multiStream, all video-
//  specific).
//
//  This same engine now serves both Ginga content types — manga modules
//  (Mangaworld) and comic modules (none working yet, see MangaServiceManager)
//  — so a module tags which one it is via `kind`. Optional rather than
//  required: it's stored inline as part of the JSON-encoded jsonMetadata
//  string on MangaServiceEntity (not a separate Core Data attribute), so any
//  module.json fetched before this field existed decodes fine and just
//  defaults to manga via `moduleKind`.
//

import Foundation
import CoreData

enum GingaModuleKind: String, Codable {
    case manga
    case comic
}

public struct MangaServiceMetadata: Codable, Hashable {
    let sourceName: String
    let author: Author
    let iconUrl: String
    let version: String
    let language: String
    let baseUrl: String
    let searchBaseUrl: String
    let scriptUrl: String
    let kind: String?
    let settings: Bool?

    var moduleKind: GingaModuleKind { kind.flatMap(GingaModuleKind.init(rawValue:)) ?? .manga }

    struct Author: Codable, Hashable {
        let name: String
        let icon: String
    }
}

public struct MangaService: Identifiable, Hashable, Codable {
    public let id: UUID
    let metadata: MangaServiceMetadata
    let jsScript: String
    let url: String
    let isActive: Bool
    let sortIndex: Int64
    /// Opt-in per module for the manual "controlla aggiornamenti" check
    /// (see Ginga/Modules/MangaUpdatesChecker.swift).
    var notificationsEnabled: Bool = false

    private enum CodingKeys: String, CodingKey {
        case id, metadata, jsScript, url, isActive, sortIndex, notificationsEnabled
    }
}

extension MangaService {
    /// See the same custom init(from:) on Service in ServicesEntity.swift —
    /// without it, a backup made before `notificationsEnabled` existed
    /// fails to decode at all instead of just defaulting it to false.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        metadata = try container.decode(MangaServiceMetadata.self, forKey: .metadata)
        jsScript = try container.decode(String.self, forKey: .jsScript)
        url = try container.decode(String.self, forKey: .url)
        isActive = try container.decode(Bool.self, forKey: .isActive)
        sortIndex = try container.decode(Int64.self, forKey: .sortIndex)
        notificationsEnabled = try container.decodeIfPresent(Bool.self, forKey: .notificationsEnabled) ?? false
    }
}

@objc(MangaServiceEntity)
public class MangaServiceEntity: NSManagedObject { }

extension MangaServiceEntity {
    @nonobjc public class func fetchRequest() -> NSFetchRequest<MangaServiceEntity> {
        return NSFetchRequest<MangaServiceEntity>(entityName: "MangaServiceEntity")
    }

    @NSManaged public var id: UUID?
    @NSManaged public var jsonMetadata: String?
    @NSManaged public var jsScript: String?
    @NSManaged public var url: String?
    @NSManaged public var isActive: Bool
    @NSManaged public var sortIndex: Int64
    @NSManaged public var notificationsEnabled: Bool

    override public func awakeFromInsert() {
        super.awakeFromInsert()
        if id == nil { id = UUID() }
    }
}

extension MangaServiceEntity: Identifiable { }

extension MangaServiceEntity {
    var asModel: MangaService? {
        guard let id, let jsonMetadata, let jsScript, let url,
              let data = jsonMetadata.data(using: .utf8),
              let metadata = try? JSONDecoder().decode(MangaServiceMetadata.self, from: data)
        else {
            Logger.shared.log("MangaServiceEntity is malformed or incomplete", type: "MangaServiceStore")
            return nil
        }

        return MangaService(id: id, metadata: metadata, jsScript: jsScript, url: url, isActive: isActive, sortIndex: sortIndex, notificationsEnabled: notificationsEnabled)
    }
}
