//
//  InboxStoreModel.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 10/29/26.
//

import CoreData

/// The Core Data model, built in code so there is no resource bundle to find from an extension and no
/// module-name lookup for a managed-object subclass: the entity class is plain `NSManagedObject`.
package enum InboxStoreModel {
    package static let entityName = "InboxMessage"

    package enum Columns {
        package static let companyID = "companyID"
        package static let id = "id"
        /// The envelope's `created_at`, else when this device received the message. Orders the inbox.
        package static let createdAt = "createdAt"
        /// When this device first stored the message. Set once at insert and never changed.
        package static let receivedAt = "receivedAt"
        package static let expiresAt = "expiresAt"

        package static let channel = "channel"
        package static let classificationType = "classificationType"
        package static let topic = "topic"
        package static let pinned = "pinned"
        package static let priority = "priority"

        /// `state.read_at`. Nil means unread.
        package static let readAt = "readAt"
        /// `state.dismissed_at`. Nil means not archived.
        package static let dismissedAt = "dismissedAt"
        /// `state.deleted_at`. Soft delete; a deleted row is never returned by a page.
        package static let deletedAt = "deletedAt"
        /// When the message last changed (read or archive). Nil until it first does.
        package static let updatedAt = "updatedAt"

        package static let dedupeKey = "dedupeKey"
        /// The full envelope JSON, verbatim, plus the push-only extras.
        package static let payload = "payload"
    }

    package static let current: NSManagedObjectModel = makeCurrent()

    // The inbox is unreleased, so the schema changes freely with no migration. Once it ships, a schema
    // change has to be one Core Data can infer, or it needs a mapping model in the opener.

    private static func makeCurrent() -> NSManagedObjectModel {
        let entity = NSEntityDescription()
        entity.name = entityName
        entity.managedObjectClassName = NSStringFromClass(NSManagedObject.self)

        let attributes = [
            attribute(Columns.companyID, .stringAttributeType),
            attribute(Columns.id, .stringAttributeType),
            attribute(Columns.createdAt, .dateAttributeType),
            attribute(Columns.receivedAt, .dateAttributeType),
            attribute(Columns.expiresAt, .dateAttributeType, optional: true),
            attribute(Columns.channel, .stringAttributeType),
            attribute(Columns.classificationType, .stringAttributeType),
            attribute(Columns.topic, .stringAttributeType, optional: true),
            attribute(Columns.pinned, .booleanAttributeType, defaultValue: false),
            attribute(Columns.priority, .integer64AttributeType, optional: true),
            attribute(Columns.readAt, .dateAttributeType, optional: true),
            attribute(Columns.dismissedAt, .dateAttributeType, optional: true),
            attribute(Columns.deletedAt, .dateAttributeType, optional: true),
            attribute(Columns.updatedAt, .dateAttributeType, optional: true),
            attribute(Columns.dedupeKey, .stringAttributeType, optional: true),
            attribute(Columns.payload, .binaryDataAttributeType)
        ]
        entity.properties = attributes
        entity.uniquenessConstraints = [[Columns.id]]
        entity.indexes = [
            index("byCompanyAndCreatedAt", [Columns.companyID, Columns.createdAt, Columns.id], in: attributes),
            index("byDedupeKey", [Columns.dedupeKey], in: attributes)
        ]

        let model = NSManagedObjectModel()
        model.entities = [entity]
        return model
    }

    private static func attribute(
        _ name: String,
        _ type: NSAttributeType,
        optional: Bool = false,
        defaultValue: Any? = nil
    ) -> NSAttributeDescription {
        let attribute = NSAttributeDescription()
        attribute.name = name
        attribute.attributeType = type
        attribute.isOptional = optional
        attribute.defaultValue = defaultValue
        if type == .binaryDataAttributeType {
            attribute.allowsExternalBinaryDataStorage = false
        }
        return attribute
    }

    private static func index(
        _ name: String,
        _ keys: [String],
        in attributes: [NSAttributeDescription]
    ) -> NSFetchIndexDescription {
        let elements = keys.compactMap { key in
            attributes.first { $0.name == key }.map {
                NSFetchIndexElementDescription(property: $0, collationType: .binary)
            }
        }
        return NSFetchIndexDescription(name: name, elements: elements)
    }
}
