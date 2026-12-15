//
//  InboxPayload.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 10/8/26.
//

import Foundation
import KlaviyoFoundation

/// Helpers for reading an APNs `userInfo` scalar, whose numbers arrive as `NSNumber`.
/// Nested dictionaries are read with `PayloadValue.dictionary`.
package enum InboxPayload {
    private static let deviceTokenKey = "pt"
    private static let emptyJSONObject = Data("{}".utf8)

    /// A string, or a number rendered as one. `nil` for null, containers and everything else.
    package static func string(_ value: Any?) -> String? {
        if let string = value as? String { return string }
        if let number = value as? NSNumber { return numberText(number) }
        return nil
    }

    /// Like `string`, but nested dictionaries and arrays become compact JSON. `nil` for null.
    ///
    /// The text is written here and not by `JSONSerialization`, whose `.sortedKeys` order is the OS's own
    /// collation (numeric and case-insensitive: `a2` before `a10`, `a` before `B`), not a fixed rule.
    /// - Object keys are in UTF-16 code unit order: `A` before `a`, `a10` before `a2`.
    /// - Strings escape only `"`, `\` and control characters (below U+0020). `/` and non-ASCII are written as is.
    /// - A number is written as at the top level (see `numberText`), and a boolean is `true` or `false`.
    /// - A null inside a nested value is kept as `null`.
    package static func stringified(_ value: Any?) -> String? {
        guard let value, !(value is NSNull) else { return nil }
        if let string = string(value) { return string }
        return compactJSON(jsonSafe(value))
    }

    package static func int(_ value: Any?) -> Int? {
        if let int = value as? Int { return int }
        if let double = value as? Double { return intClamped(double) }
        if let number = value as? NSNumber { return intClamped(number.doubleValue) }
        if let string = value as? String {
            let trimmed = string.trimmingCharacters(in: .whitespaces)
            return Int(trimmed)
        }
        return nil
    }

    package static func bool(_ value: Any?) -> Bool? {
        if let bool = value as? Bool { return bool }
        guard let double = (value as? Int).map(Double.init) ?? (value as? NSNumber)?.doubleValue,
              let int = intClamped(double) else { return nil }
        return int != 0
    }

    /// ISO 8601 (with or without fractional seconds), or epoch seconds or milliseconds.
    package static func date(_ value: Any?) -> Date? {
        if let string = value as? String {
            return Date(iso8601: string) ?? Double(string).flatMap(epoch)
        }
        if let number = value as? NSNumber { return epoch(number.doubleValue) }
        return nil
    }

    /// JSON of a properties dictionary (`_k`) with the top-level device token removed.
    package static func snapshot(_ properties: [String: Any]) -> Data {
        var safe = jsonSafe(properties) as? [String: Any] ?? [:]
        safe.removeValue(forKey: deviceTokenKey)
        return serialize(safe)
    }

    /// Every entry of a properties dictionary (`_k`) as strings, with the top-level device token removed.
    /// Booleans and numbers become their text (`true` is `"1"`, since a decoded boolean is an `NSNumber`),
    /// nested values become compact JSON with sorted keys, and null is dropped.
    package static func attributionProperties(_ properties: [String: Any]) -> [String: String] {
        var result: [String: String] = [:]
        for (key, value) in properties where key != deviceTokenKey {
            if let string = stringified(value) { result[key] = string }
        }
        return result
    }

    // MARK: - Private

    /// `nil` for non-finite values, which `Double(_:)` accepts from strings like "nan" and "inf".
    private static func epoch(_ number: Double) -> Date? {
        guard number.isFinite else { return nil }
        // Anything past year ~5138 in seconds is milliseconds.
        return Date(timeIntervalSince1970: number > 1e11 ? number / 1000 : number)
    }

    /// Truncates toward zero like `Int(_:)`, but returns `nil` instead of trapping when the value
    /// is non-finite or outside `Int.min...Int.max`. The capture path must never crash the NSE.
    private static func intClamped(_ double: Double) -> Int? {
        guard double.isFinite else { return nil }
        return Int(exactly: double.rounded(.towardZero))
    }

    /// Recursively converts a value into something `JSONSerialization` accepts: string keys only,
    /// non-finite numbers, `Date` and `Data` stringified, and anything unknown described.
    private static func jsonSafe(_ value: Any) -> Any {
        switch value {
        case let dictionary as [AnyHashable: Any]:
            var result: [String: Any] = [:]
            for (key, element) in dictionary {
                if let key = key as? String { result[key] = jsonSafe(element) }
            }
            return result
        case let array as [Any]:
            return array.map(jsonSafe)
        case let string as String:
            return string
        case let number as NSNumber:
            return number.doubleValue.isFinite ? number : "\(number)"
        case is NSNull:
            return NSNull()
        case let date as Date:
            return date.iso8601String
        case let data as Data:
            return data.base64EncodedString()
        default:
            return "\(value)"
        }
    }

    /// Compact JSON for a value `jsonSafe` produced. See `stringified` for the rules.
    private static func compactJSON(_ value: Any) -> String {
        switch value {
        case let dictionary as [String: Any]:
            let members = dictionary.keys
                .sorted { Array($0.utf16).lexicographicallyPrecedes(Array($1.utf16)) }
                .map { "\(quoted($0)):\(compactJSON(dictionary[$0] ?? NSNull()))" }
            return "{" + members.joined(separator: ",") + "}"
        case let array as [Any]:
            return "[" + array.map(compactJSON).joined(separator: ",") + "]"
        case let string as String:
            return quoted(string)
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "true" : "false" }
            return numberText(number)
        case is NSNull:
            return "null"
        default:
            return quoted("\(value)")
        }
    }

    /// A number as text, the same at the top level and inside a nested value. An integer is its digits.
    /// A double is the shortest text that reads back as the same double, with no exponent and no trailing
    /// zeros: `1e21` is `1000000000000000000000`, `1e-5` is `0.00001`, `1.0` is `1` and `-0.0` is `0`.
    /// A boolean keeps `NSNumber.stringValue` (`1` or `0`).
    ///
    /// `NSNumber.stringValue` is not used for a double: it keeps 15 digits (`0.30000000000000004` becomes
    /// `0.3`) and writes an exponent for large and small values, in Foundation's own format.
    private static func numberText(_ number: NSNumber) -> String {
        guard CFGetTypeID(number) != CFBooleanGetTypeID(), CFNumberIsFloatType(number) else {
            return number.stringValue
        }
        let double = number.doubleValue
        guard double.isFinite else { return number.stringValue }
        return plainDecimal(double)
    }

    /// `Double.description` (the shortest round-trip text) with any exponent written out as plain digits.
    private static func plainDecimal(_ double: Double) -> String {
        if double == 0 { return "0" }
        var text = double.description
        let negative = text.hasPrefix("-")
        if negative { text.removeFirst() }

        var exponent = 0
        if let marker = text.firstIndex(where: { $0 == "e" || $0 == "E" }) {
            exponent = Int(text[text.index(after: marker)...]) ?? 0
            text = String(text[..<marker])
        }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        let whole = String(parts[0])
        let fraction = parts.count > 1 ? String(parts[1]) : ""

        // `digits` read with the decimal point `pointIndex` digits in. It can lie outside the digits.
        let digits = whole + fraction
        let pointIndex = whole.count + exponent
        var integer: String
        var decimals: String
        if pointIndex <= 0 {
            integer = "0"
            decimals = String(repeating: "0", count: -pointIndex) + digits
        } else if pointIndex >= digits.count {
            integer = digits + String(repeating: "0", count: pointIndex - digits.count)
            decimals = ""
        } else {
            integer = String(digits.prefix(pointIndex))
            decimals = String(digits.dropFirst(pointIndex))
        }
        integer = String(integer.drop { $0 == "0" })
        if integer.isEmpty { integer = "0" }
        while decimals.hasSuffix("0") { decimals.removeLast() }

        return (negative ? "-" : "") + integer + (decimals.isEmpty ? "" : "." + decimals)
    }

    /// A JSON string literal that escapes only what JSON requires: `"`, `\` and control characters.
    private static func quoted(_ string: String) -> String {
        var result = "\""
        for scalar in string.unicodeScalars {
            switch scalar {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "\u{08}": result += "\\b"
            case "\u{0C}": result += "\\f"
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            case _ where scalar.value < 0x20: result += String(format: "\\u%04x", scalar.value)
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result + "\""
    }

    /// `JSONSerialization.data` raises an Objective-C exception on invalid input, which Swift cannot
    /// catch, so validity is checked first.
    private static func serialize(_ object: Any) -> Data {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
            return emptyJSONObject
        }
        return data
    }
}
