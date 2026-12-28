//
//  Bundle+BackgroundModes.swift
//  klaviyo-swift-sdk
//

import Foundation

extension Bundle {
    enum BackgroundModes {
        static let infoPlistKey = "UIBackgroundModes"
        static let location = "location"

        static func declaresLocation(in infoDictionary: [String: Any]?) -> Bool {
            guard let modes = infoDictionary?[infoPlistKey] as? [String] else { return false }
            return modes.contains(location)
        }
    }

    /// Whether this bundle's Info.plist lists `location` under `UIBackgroundModes`.
    var declaresLocationBackgroundMode: Bool {
        BackgroundModes.declaresLocation(in: infoDictionary)
    }
}
