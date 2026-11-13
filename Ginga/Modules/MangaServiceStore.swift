//
//  MangaServiceStore.swift
//  Hoshi
//
//  Core Data store for installed manga modules — mirrors
//  Hoshi/Modules/ServiceStore.swift against MangaServiceModels instead.
//

import CoreData

public final class MangaServiceStore {
    public static let shared = MangaServiceStore()

    private var container: NSPersistentContainer?

    private init() {
        let container = NSPersistentContainer(name: "MangaServiceModels")
        container.loadPersistentStores { _, error in
            if let error {
                Logger.shared.log("Failed to load manga service store: \(error.localizedDescription)", type: "MangaServiceStore")
            } else {
                container.viewContext.automaticallyMergesChangesFromParent = true
                container.viewContext.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy
            }
        }
        self.container = container
    }

    public func storeService(id: UUID, url: String, jsonMetadata: String, jsScript: String, isActive: Bool, notificationsEnabled: Bool = false) {
        guard let container else { return }

        container.viewContext.performAndWait {
            let context = container.viewContext
            let fetchRequest: NSFetchRequest<MangaServiceEntity> = MangaServiceEntity.fetchRequest()
            fetchRequest.predicate = NSPredicate(format: "id == %@", id as CVarArg)
            fetchRequest.fetchLimit = 1

            do {
                let service: MangaServiceEntity
                if let existing = try context.fetch(fetchRequest).first {
                    service = existing
                } else {
                    service = MangaServiceEntity(context: context)
                    service.id = id
                    let countRequest: NSFetchRequest<MangaServiceEntity> = MangaServiceEntity.fetchRequest()
                    service.sortIndex = Int64(try context.count(for: countRequest))
                }

                service.url = url
                service.jsonMetadata = jsonMetadata
                service.jsScript = jsScript
                service.isActive = isActive
                service.notificationsEnabled = notificationsEnabled

                if context.hasChanges { try context.save() }
            } catch {
                Logger.shared.log("Failed to store manga service: \(error.localizedDescription)", type: "MangaServiceStore")
            }
        }
    }

    public func getEntities() -> [MangaServiceEntity] {
        guard let container else { return [] }
        var result: [MangaServiceEntity] = []
        container.viewContext.performAndWait {
            let request: NSFetchRequest<MangaServiceEntity> = MangaServiceEntity.fetchRequest()
            request.sortDescriptors = [NSSortDescriptor(key: "sortIndex", ascending: true)]
            result = (try? container.viewContext.fetch(request)) ?? []
        }
        return result
    }

    public func getServices() -> [MangaService] {
        getEntities().compactMap { $0.asModel }
    }

    public func remove(_ service: MangaService) {
        guard let container else { return }
        container.viewContext.performAndWait {
            let request: NSFetchRequest<MangaServiceEntity> = MangaServiceEntity.fetchRequest()
            request.predicate = NSPredicate(format: "id == %@", service.id as CVarArg)
            guard let entity = try? container.viewContext.fetch(request).first else { return }
            container.viewContext.delete(entity)
            try? container.viewContext.save()
        }
    }

    public func save() {
        guard let container, container.viewContext.hasChanges else { return }
        container.viewContext.performAndWait {
            try? container.viewContext.save()
        }
    }
}
