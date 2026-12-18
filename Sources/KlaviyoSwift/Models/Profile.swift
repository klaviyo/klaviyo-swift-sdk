//
//  Profile.swift
//
//
//  Created by Ajay Subramanya on 8/6/24.
//

import Foundation
import KlaviyoCore

public struct Profile: Equatable, Codable {
    public enum ProfileKey: Equatable, Hashable, Codable {
        case firstName
        case lastName
        case address1
        case address2
        case title
        case organization
        case city
        case region
        case country
        case zip
        case image
        case latitude
        case longitude
        case custom(customKey: String)

        static let timezoneKey = "timezone"

        /// Time zone name, sent as `location.timezone`.
        /// We recommend using time zones from the IANA Time Zone Database, such as `America/New_York`.
        public static var timezone: ProfileKey {
            .custom(customKey: timezoneKey)
        }
    }

    public struct Location: Equatable, Codable {
        public var address1: String?
        public var address2: String?
        public var city: String?
        public var country: String?
        public var latitude: Double?
        public var longitude: Double?
        public var region: String?
        public var zip: String?
        public var timezone: String?

        /// - Parameters:
        ///   - address1: First line of street address
        ///   - address2: Second line of street address
        ///   - city: city name
        ///   - country: country name
        ///   - latitude: Latitude coordinate. We recommend providing a precision of four decimal places.
        ///   - longitude: Longitude coordinate. We recommend providing a precision of four decimal places.
        ///   - region: Region within a country, such as state or province
        ///   - zip: Zip code
        ///   - timezone: Time zone name. We recommend using time zones from the IANA Time Zone Database.
        public init(address1: String? = nil,
                    address2: String? = nil,
                    city: String? = nil,
                    country: String? = nil,
                    latitude: Double? = nil,
                    longitude: Double? = nil,
                    region: String? = nil,
                    zip: String? = nil,
                    timezone: String? = nil) {
            self.address1 = address1
            self.address2 = address2
            self.city = city
            self.country = country
            self.latitude = latitude
            self.longitude = longitude
            self.region = region
            self.zip = zip
            self.timezone = timezone ?? environment.timeZone()
        }
    }

    public let email: String?
    public let phoneNumber: String?
    public let externalId: String?
    public let firstName: String?
    public let lastName: String?
    public let organization: String?
    public let title: String?
    public let image: String?
    public let location: Location?
    public var properties: [String: Any] {
        _properties.value as! [String: Any]
    }

    let _properties: KlaviyoAnyCodable

    /// Returns `true` if the profile contains any data beyond the three identifier fields
    /// (email, phoneNumber, externalId). Used to decide whether to skip a redundant API
    /// call when the caller's identifiers haven't changed.
    var hasNonIdentifierData: Bool {
        self != Profile(email: email, phoneNumber: phoneNumber, externalId: externalId)
    }

    /// Create or update properties about a profile without tracking an associated event.
    /// - Parameters:
    ///   - email: Individual's email address
    ///   - phoneNumber: Individual's phone number in E.164 format
    ///   - externalId: A unique identifier used by customers to associate Klaviyo profiles with profiles in an external system, such as a point-of-sale system. Format varies based on the external system.
    ///   - firstName: Individual's first name
    ///   - lastName: Individual's last name
    ///   - organization: Individual's organization name
    ///   - title: Individual's title
    ///   - image: URL pointing to the location of a profile image
    ///   - location: Individual location
    ///   - properties: An object containing key/value pairs for any custom properties assigned to this profile
    public init(email: String? = nil,
                phoneNumber: String? = nil,
                externalId: String? = nil,
                firstName: String? = nil,
                lastName: String? = nil,
                organization: String? = nil,
                title: String? = nil,
                image: String? = nil,
                location: Location? = nil,
                properties: [String: Any]? = nil) {
        self.email = email
        self.phoneNumber = phoneNumber
        self.externalId = externalId
        self.firstName = firstName
        self.lastName = lastName
        self.organization = organization
        self.title = title
        self.image = image
        self.location = location
        _properties = KlaviyoAnyCodable(properties ?? [:])
    }
}

extension Profile {
    static func updateProfileWithProperties(
        email: String? = nil,
        phoneNumber: String? = nil,
        externalId: String? = nil,
        dict: [Profile.ProfileKey: KlaviyoAnyEncodable]
    ) -> Self {
        var firstName: String?
        var lastName: String?
        var address1: String?
        var address2: String?
        var title: String?
        var organization: String?
        var city: String?
        var region: String?
        var country: String?
        var zip: String?
        var image: String?
        var latitude: Double?
        var longitude: Double?
        var timezone: String?
        var customProperties: [String: Any] = [:]

        for (key, value) in dict {
            switch key {
            case .firstName:
                firstName = value.value as? String
            case .lastName:
                lastName = value.value as? String
            case .address1:
                address1 = value.value as? String
            case .address2:
                address2 = value.value as? String
            case .title:
                title = value.value as? String
            case .organization:
                organization = value.value as? String
            case .city:
                city = value.value as? String
            case .region:
                region = value.value as? String
            case .country:
                country = value.value as? String
            case .zip:
                zip = value.value as? String
            case .image:
                image = value.value as? String
            case .latitude:
                latitude = value.value as? Double
            case .longitude:
                longitude = value.value as? Double
            case .custom(customKey: ProfileKey.timezoneKey):
                timezone = value.value as? String
            case let .custom(customKey: customKey):
                customProperties[customKey] = value.value
            }
        }

        let location = Profile.Location(
            address1: address1,
            address2: address2,
            city: city,
            country: country,
            latitude: latitude,
            longitude: longitude,
            region: region,
            zip: zip,
            timezone: timezone
        )

        let profile = Profile(
            email: email,
            phoneNumber: phoneNumber,
            externalId: externalId,
            firstName: firstName,
            lastName: lastName,
            organization: organization,
            title: title,
            image: image,
            location: location,
            properties: customProperties
        )

        return profile
    }
}
