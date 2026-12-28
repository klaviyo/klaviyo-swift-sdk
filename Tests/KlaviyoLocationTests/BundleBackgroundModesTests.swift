//
//  BundleBackgroundModesTests.swift
//  klaviyo-swift-sdk
//

@testable import KlaviyoLocation
import Foundation
import XCTest

final class BundleBackgroundModesTests: XCTestCase {
    func test_declaresLocation_true_when_location_listed() {
        XCTAssertTrue(Bundle.BackgroundModes.declaresLocation(in: ["UIBackgroundModes": ["fetch", "location"]]))
    }

    func test_declaresLocation_false_when_location_not_listed() {
        XCTAssertFalse(Bundle.BackgroundModes.declaresLocation(in: ["UIBackgroundModes": ["remote-notification"]]))
    }

    func test_declaresLocation_false_when_value_is_not_string_array() {
        XCTAssertFalse(Bundle.BackgroundModes.declaresLocation(in: ["UIBackgroundModes": "location"]))
    }

    func test_declaresLocation_false_when_key_or_dictionary_missing() {
        XCTAssertFalse(Bundle.BackgroundModes.declaresLocation(in: [:]))
        XCTAssertFalse(Bundle.BackgroundModes.declaresLocation(in: nil))
    }
}
