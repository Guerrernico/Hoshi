//
//  ServicesEntity.swift
//  Hoshi
//
//  Ported verbatim from LunaNew's Services.swift — the module manifest shape
//  (matches module.json exactly) and its Core Data-backed entity.
//

import Foundation
import CoreData

public struct ServiceMetadata: Codable, Hashable {
    let sourceName: String
    let author: Author
    let iconUrl: String
    let version: String
    let language: String
    let baseUrl: String
    let streamType: String
    let quality: String
    let searchBaseUrl: String
    let scriptUrl: String
    let softsub: Bool?
    let multiStream: Bool?
    let multiSubs: Bool?
    let type: String?
    let novel: Bool?
    let settings: Bool?

    struct Author: Codable, Hashable {
        let name: String
        let icon: String
    }
}

public struct Service: Identifiable, Hashable, Codable {
    public let id: UUID
    let metadata: ServiceMetadata
    let jsScript: String
    let url: String
    let isActive: Bool
    let sortIndex: Int64
    /// Opt-in per module for the manual "controlla aggiornamenti" check
    /// (see Hoshi/Modules/UpdatesChecker.swift).
    var notificationsEnabled: Bool = false

    /// Swift's synthesized Decodable requires a key to be present even when
    /// the property has a Swift-level default — without this, decoding any
    /// backup made before `notificationsEnabled` existed throws
    /// keyNotFound and the whole import fails. Declaring this init in an
    /// extension (not the struct body) keeps the compiler-generated
    /// memberwise initializer working for every other call site.
    private enum CodingKeys: String, CodingKey {
        case id, metadata, jsScript, url, isActive, sortIndex, notificationsEnabled
    }

    /// A leftover from the three modules Hoshi used to auto-install on first
    /// launch (removed on request): those didn't have their manifest hosted
    /// anywhere on their own — only their script was (at `metadata.scriptUrl`)
    /// — so they were stored with a `bundled://` marker instead of a real
    /// manifest URL. Kept for any device that already has one installed;
    /// nothing creates a new one anymore.
    var isBundled: Bool { url.hasPrefix("bundled://") }
}

extension Service {
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        metadata = try container.decode(ServiceMetadata.self, forKey: .metadata)
        jsScript = try container.decode(String.self, forKey: .jsScript)
        url = try container.decode(String.self, forKey: .url)
        isActive = try container.decode(Bool.self, forKey: .isActive)
        sortIndex = try container.decode(Int64.self, forKey: .sortIndex)
        notificationsEnabled = try container.decodeIfPresent(Bool.self, forKey: .notificationsEnabled) ?? false
    }
}

@objc(ServiceEntity)
public class ServiceEntity: NSManagedObject { }

extension ServiceEntity {
    @nonobjc public class func fetchRequest() -> NSFetchRequest<ServiceEntity> {
        return NSFetchRequest<ServiceEntity>(entityName: "ServiceEntity")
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
        if id == nil {
            let temp = UUID()
            id = temp
            Logger.shared.log("Added empty ServiceEntity: \(temp)", type: "ServiceStore")
        }
    }
}

extension ServiceEntity: Identifiable { }

extension ServiceEntity {
    var asModel: Service? {
        guard
            let id = self.id,
            let jsonMetadata = self.jsonMetadata,
            let jsScript = self.jsScript,
            let url = self.url
        else {
            return nil
        }

        guard let data = jsonMetadata.data(using: .utf8) else {
            Logger.shared.log("ServiceEntity jsonMetadata is empty", type: "ServiceStore")
            return nil
        }

        var metadata: ServiceMetadata? = nil
        do {
            metadata = try JSONDecoder().decode(ServiceMetadata.self, from: data)
        } catch {
            Logger.shared.log("Failed to decode ServiceMetadata for ServiceEntity \(id.uuidString): \(error.localizedDescription)", type: "ServiceStore")
            return nil
        }

        guard let metadata else {
            Logger.shared.log("ServiceEntity jsonMetadata is malformed", type: "ServiceStore")
            return nil
        }

        return Service(
            id: id,
            metadata: metadata,
            jsScript: jsScript,
            url: url,
            isActive: isActive,
            sortIndex: sortIndex,
            notificationsEnabled: notificationsEnabled
        )
    }
}
