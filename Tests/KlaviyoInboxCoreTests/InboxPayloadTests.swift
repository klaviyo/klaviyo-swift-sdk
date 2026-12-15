//
//  InboxPayloadTests.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 10/8/26.
//

import Foundation
import KlaviyoInboxCore
#if canImport(Testing)
import Testing

@Suite
struct InboxPayloadTests {
    private func json(_ data: Data) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test
    func stringAcceptsNumbersAndRejectsNullAndContainers() {
        #expect(InboxPayload.string("x") == "x")
        #expect(InboxPayload.string(42) == "42")
        #expect(InboxPayload.string(NSNull()) == nil)
        #expect(InboxPayload.string(["a"]) == nil)
        #expect(InboxPayload.string(nil) == nil)
    }

    @Test
    func stringifiedHandlesNestedValuesAndNull() {
        #expect(InboxPayload.stringified("x") == "x")
        #expect(InboxPayload.stringified(2) == "2")
        #expect(InboxPayload.stringified(["b": 1, "a": 2]) == #"{"a":2,"b":1}"#)
        #expect(InboxPayload.stringified([1, 2]) == "[1,2]")
        #expect(InboxPayload.stringified(NSNull()) == nil)
    }

    // The cases below pin the exact nested-value text, which must not change between releases or platforms.

    @Test
    func stringifiedSortsNestedKeysByUTF16UnitNotByFoundationCollation() {
        // Foundation's `.sortedKeys` would write a2 before a10 and a before A; UTF-16 order does not.
        #expect(InboxPayload.stringified(["a10": 1, "a2": 2]) == #"{"a10":1,"a2":2}"#)
        let items = InboxPayload.stringified(["item10": 1, "item9": 2, "item1": 3])
        #expect(items == #"{"item1":3,"item10":1,"item9":2}"#)
        #expect(InboxPayload.stringified(["b": 1, "B": 2, "a": 3, "A": 4]) == #"{"A":4,"B":2,"a":3,"b":1}"#)
        #expect(InboxPayload.stringified(["é": 1, "z": 2, "e": 3]) == #"{"e":3,"z":2,"é":1}"#)
        #expect(InboxPayload.stringified(["_x": 1, "1": 2, "a": 3, "-": 4]) == #"{"-":4,"1":2,"_x":1,"a":3}"#)
    }

    @Test
    func stringifiedOrdersASupplementaryCharacterBeforeAHighBasicOneByUTF16Unit() {
        // U+1F600 is above U+FFFD by code point, but below it in UTF-16 (a surrogate pair starts at U+D800).
        #expect(InboxPayload.stringified(["\u{1F600}": 1, "\u{FFFD}": 2]) == "{\"\u{1F600}\":1,\"\u{FFFD}\":2}")
    }

    @Test
    func stringifiedSortsKeysInsideArraysAndDeeperObjects() {
        let value: [Any] = [["b": 1, "a": 2], ["d": ["z": 1, "y": 2]]]
        #expect(InboxPayload.stringified(value) == #"[{"a":2,"b":1},{"d":{"y":2,"z":1}}]"#)
    }

    @Test
    func stringifiedEscapesOnlyWhatJSONRequires() {
        #expect(InboxPayload.stringified(["u": "a/b"]) == #"{"u":"a/b"}"#)
        #expect(InboxPayload.stringified(["u": "café 😀"]) == #"{"u":"café 😀"}"#)
        #expect(InboxPayload.stringified(["u": "say \"hi\" \\ now"]) == #"{"u":"say \"hi\" \\ now"}"#)
        #expect(InboxPayload.stringified(["u": "a\nb\tc\u{01}"]) == #"{"u":"a\nb\tc\u0001"}"#)
        // A key is quoted the same way.
        #expect(InboxPayload.stringified(["a/b": 1]) == #"{"a/b":1}"#)
    }

    @Test
    func stringifiedWritesNestedNumbersAndBooleansLikeTheTopLevelOnes() {
        let nested = InboxPayload.stringified(["n": 1.0, "d": 0.1, "i": 3, "t": true, "f": false, "z": NSNull()])
        #expect(nested == #"{"d":0.1,"f":false,"i":3,"n":1,"t":true,"z":null}"#)
        #expect(InboxPayload.string(0.1) == "0.1")
    }

    @Test
    func numbersAreTheShortestRoundTripDecimalWithNoExponent() throws {
        // Parsed from JSON text, as a push payload arrives.
        let cases: [(json: String, text: String)] = [
            ("1e21", "1000000000000000000000"),
            ("1e16", "10000000000000000"),
            ("1e15", "1000000000000000"),
            ("1e-5", "0.00001"),
            ("1.0E-7", "0.0000001"),
            ("0.30000000000000004", "0.30000000000000004"),
            ("-0.0", "0"),
            ("1.0", "1"),
            ("1.5", "1.5"),
            ("-2.50", "-2.5"),
            ("0.1", "0.1"),
            ("123456.789", "123456.789"),
            ("5e-324", "0." + String(repeating: "0", count: 323) + "5"),
            ("3", "3"),
            ("-7", "-7")
        ]
        for (json, text) in cases {
            let parsed = try #require(
                JSONSerialization.jsonObject(with: Data("[\(json)]".utf8)) as? [Any]
            )
            #expect(InboxPayload.string(parsed[0]) == text, "top level \(json)")
            #expect(InboxPayload.stringified(["n": parsed[0]]) == "{\"n\":\(text)}", "nested \(json)")
        }
    }

    @Test
    func integersKeepEveryDigitAndBooleansStayOneOrZero() {
        #expect(InboxPayload.string(NSNumber(value: Int64.max)) == "9223372036854775807")
        #expect(InboxPayload.string(NSNumber(value: UInt64.max)) == "18446744073709551615")
        #expect(InboxPayload.string(true) == "1")
        #expect(InboxPayload.string(false) == "0")
    }

    @Test
    func intAcceptsIntDoubleNumericStringAndRejectsJunk() {
        #expect(InboxPayload.int(3) == 3)
        #expect(InboxPayload.int(3.7) == 3)
        #expect(InboxPayload.int(" 5 ") == 5)
        #expect(InboxPayload.int(NSNumber(value: 9)) == 9)
        #expect(InboxPayload.int("abc") == nil)
        #expect(InboxPayload.int(Double.nan) == nil)
        #expect(InboxPayload.int(NSNull()) == nil)
    }

    @Test
    func intRejectsOutOfRangeFiniteDoublesWithoutTrapping() {
        #expect(InboxPayload.int(1e30) == nil)
        #expect(InboxPayload.int(-1e30) == nil)
        #expect(InboxPayload.int(NSNumber(value: 1e30)) == nil)
        #expect(InboxPayload.int(Double(Int.max)) == nil)
        #expect(InboxPayload.int(3) == 3)
        #expect(InboxPayload.int(3.7) == 3)
        #expect(InboxPayload.int(" 5 ") == 5)
    }

    @Test
    func boolAcceptsBoolAndZeroOne() {
        #expect(InboxPayload.bool(true) == true)
        #expect(InboxPayload.bool(1) == true)
        #expect(InboxPayload.bool(0) == false)
        #expect(InboxPayload.bool(2) == true)
        #expect(InboxPayload.bool(NSNumber(value: true)) == true)
        #expect(InboxPayload.bool("yes") == nil)
        #expect(InboxPayload.bool(nil) == nil)
    }

    @Test
    func boolRejectsNonFiniteAndOutOfRangeNumbers() {
        #expect(InboxPayload.bool(NSNumber(value: 1e30)) == nil)
        #expect(InboxPayload.bool(Double.nan) == nil)
        #expect(InboxPayload.bool(-1e30) == nil)
    }

    @Test
    func dateAcceptsISOAndEpochSecondsAndMilliseconds() {
        let base = Date(timeIntervalSince1970: 1_791_460_800)
        // ISO parsing itself is covered by `DateISO8601Tests`; this checks `date` delegates to it.
        #expect(InboxPayload.date("2026-10-08T12:00:00Z") == base)
        #expect(InboxPayload.date(1_791_460_800) == base)
        #expect(InboxPayload.date(1_791_460_800_000) == base)
        #expect(InboxPayload.date("1791460800") == base)
        #expect(InboxPayload.date("not a date") == nil)
        #expect(InboxPayload.date(nil) == nil)
    }

    @Test
    func snapshotSanitizesValuesJSONCannotRepresent() throws {
        let properties: [String: Any] = [
            "nan": Double.nan,
            "data": Data([1, 2, 3]),
            "date": Date(timeIntervalSince1970: 0),
            "null": NSNull(),
            "nested": ["list": [1, "two", Data([4])]]
        ]
        let snapshot = try json(InboxPayload.snapshot(properties))
        #expect(snapshot["data"] as? String == Data([1, 2, 3]).base64EncodedString())
        #expect(snapshot["date"] as? String == "1970-01-01T00:00:00Z")
        #expect(snapshot["nan"] is String)
        #expect(snapshot["null"] is NSNull)
        #expect(snapshot.count == 5)
    }

    @Test
    func propertiesSnapshotRemovesTopLevelDeviceToken() throws {
        let input: [String: Any] = ["tm": "t", "pt": "secret", "$flow": "F1"]
        let snapshot = try json(InboxPayload.snapshot(input))
        #expect(snapshot["pt"] == nil)
        #expect(snapshot["$flow"] as? String == "F1")
    }
}

#endif
