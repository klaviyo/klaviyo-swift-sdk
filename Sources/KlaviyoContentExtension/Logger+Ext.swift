//
//  Logger+Ext.swift
//

import OSLog

@available(iOS 14.0, *)
extension Logger {
    private static let subsystem = "com.klaviyo.klaviyo-swift-sdk.klaviyoContentExtension"

    /// Logger for the carousel content extension
    static let carousel = Logger(subsystem: subsystem, category: "Carousel")
}
