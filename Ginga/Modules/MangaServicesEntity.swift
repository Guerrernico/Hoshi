//
//  MangaServicesEntity.swift
//  Hoshi
//
//  Manga module manifest shape + its Core Data-backed entity — mirrors
//  Hoshi/Modules/ServicesEntity.swift, trimmed to what a manga module
//  actually needs (no streamType/quality/softsub/multiStream, all video-
//  specific).
//

import Foundation
import CoreData

public struct MangaServiceMetadata: Codable, Hashable {
    let sourceName: String
    let author: Author
    let iconUrl: String
    let version: String
    let language: String
    let baseUrl: String
    let searchBaseUrl: String
    let scriptUrl: String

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

    /// Same `bundled://` marker convention as the video Service — see
    /// MangaFeaturedModules.
    var isBundled: Bool { url.hasPrefix("bundled://") }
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

        return MangaService(id: id, metadata: metadata, jsScript: jsScript, url: url, isActive: isActive, sortIndex: sortIndex)
    }
}
