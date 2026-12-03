//
//  InboxServerTime.swift
//  KlaviyoInbox
//

import Foundation

enum InboxServerTime {
    /// `changed_at` in UTC with milliseconds and a literal `+00:00` suffix, for example
    /// `2026-10-15T12:05:00.123+00:00`. Never `Z`. The server accepts fractions (backend source).
    ///
    /// A new formatter per call: `DateFormatter` is not safe to share across threads, and this runs
    /// at most once per change.
    static func changedAt(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS'+00:00'"
        return formatter.string(from: date)
    }
}
