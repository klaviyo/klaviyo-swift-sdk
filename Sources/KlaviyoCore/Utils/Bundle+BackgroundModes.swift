//
//  Bundle+BackgroundModes.swift
//  klaviyo-swift-sdk
//

import Foundation

extension Bundle {
    package enum BackgroundModes {
        package static let infoPlistKey = "UIBackgroundModes"
        package static let location = "location"

        package static func declaresLocation(in infoDictionary: [String: Any]?) -> Bool {
            guard let modes = infoDictionary?[infoPlistKey] as? [String] else { return false }
            return modes.contains(location)
        }
    }

    /// Whether this bundle's Info.plist lists `location` under `UIBackgroundModes`.
    package var declaresLocationBackgroundMode: Bool {
        BackgroundModes.declaresLocation(in: infoDictionary)
    }
}
