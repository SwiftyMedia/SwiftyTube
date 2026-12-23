//
//  DurationFormat.swift
//  SwiftyTube
//
//  Created by 686udjie on 10/10/2026.
//

import Foundation

/// Duration parsing and formatting shared by parsers and apps.
public enum DurationFormat: Sendable {
    private static let clock = try? NSRegularExpression(pattern: #"^(\d{1,3})[:.,](\d{2})(?:[:.,](\d{2}))?$"#)
    /// "<number> <unit>" pairs; units cover hr/hour/h, min/m, sec/s
    private static let spoken = try? NSRegularExpression(
        pattern: #"([0-9]+)\s*(hours?|hrs?|\bh\b|minutes?|mins?|\bm\b|seconds?|secs?|\bs\b)"#
    )

    /// Parses "m:ss" / "h:mm:ss" clock strings ("." and "," tolerated as
    /// separators); nil when unparseable. Anchored to the full string so
    /// counts ("1,234") and years can never read as durations.
    public static func parseClock(_ text: String) -> Int? {
        guard let match = clock?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        func group(_ i: Int) -> Int {
            guard let range = Range(match.range(at: i), in: text) else { return 0 }
            return Int(text[range]) ?? 0
        }
        if match.range(at: 3).location != NSNotFound {
            return group(1) * 3600 + group(2) * 60 + group(3)
        }
        return group(1) * 60 + group(2)
    }

    /// "m:ss" for playback positions. Never empty; clamps negatives and
    /// non-finite values to "0:00".
    public static func playbackTime(_ t: TimeInterval) -> String {
        guard t.isFinite, t > 0 else { return "0:00" }
        // Capped below 2^62 so the Int conversion can't trap
        let total = Int(min(t, 0x1p62))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return "\(hours):\(String(format: "%02d", minutes)):\(String(format: "%02d", seconds))"
        }
        return "\(minutes):\(String(format: "%02d", seconds))"
    }

    /// Parses spoken durations like "1 hr 23 mins", "45 mins" or "2 hours"; nil when absent or on overflow
    public static func parseSpoken(_ text: String) -> Int? {
        let lower = text.lowercased()
        var total = 0
        var found = false
        let range = NSRange(lower.startIndex..., in: lower)
        for match in spoken?.matches(in: lower, range: range) ?? [] {
            guard let numRange = Range(match.range(at: 1), in: lower),
                  let unitRange = Range(match.range(at: 2), in: lower) else { continue }
            // Only overflow stops ASCII digits from parsing
            guard let number = Int(lower[numRange]) else { return nil }
            let unit = String(lower[unitRange])
            let unitSeconds = unit.hasPrefix("h") ? 3600 : unit.hasPrefix("m") ? 60 : 1
            let (seconds, productOverflow) = number.multipliedReportingOverflow(by: unitSeconds)
            let (sum, sumOverflow) = total.addingReportingOverflow(seconds)
            if productOverflow || sumOverflow { return nil }
            total = sum
            found = true
        }
        return found ? total : nil
    }

    public static func shortDuration(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds)s" }
        let m = seconds / 60
        let s = seconds % 60
        return s == 0 ? "\(m)m" : "\(m)m \(s)s"
    }

    /// Seconds from any row or card, whichever place has them first; 0 when none does
    public static func parseRendererDuration(_ row: JSONNode) -> Int {
        // List rows keep the length in its own column
        for column in row["fixedColumns"].elements {
            if let seconds = firstRunClock(column.at("musicResponsiveListItemFixedColumnRenderer", "text")) { return seconds }
        }
        // Player responses give raw seconds; negative or oversized values are skipped
        if let seconds = row["lengthSeconds"]?.intOrText, seconds >= 0 { return seconds }
        // Queue rows
        if let seconds = firstRunClock(row["lengthText"]) { return seconds }
        for badge in row["badges"].elements {
            if let seconds = firstRunClock(badge.at("musicInlineBadgeRenderer", "text")) { return seconds }
        }
        return firstClock(row["subtitle"]) ?? firstClock(row.flexColumn(1)) ?? 0
    }

    private static func firstRunClock(_ text: JSONNode?) -> Int? {
        (text?["runs"]).elements.first?["text"]?.string.flatMap(parseClock)
    }

    /// The length isn't always the last run, so every run is tried
    private static func firstClock(_ text: JSONNode?) -> Int? {
        (text?["runs"]).elements
            .compactMap { ($0["text"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap(parseClock) }.first
    }
}

extension Int {
    /// "m:ss" / "h:mm:ss"; empty string when not positive.
    public var formattedDuration: String {
        guard self > 0 else { return "" }
        let hours = self / 3600
        let minutes = (self % 3600) / 60
        let secs = self % 60
        if hours > 0 {
            return "\(hours):\(String(format: "%02d", minutes)):\(String(format: "%02d", secs))"
        }
        return "\(minutes):\(String(format: "%02d", secs))"
    }

    public var wordsDuration: String {
        guard self > 0 else { return "" }
        let hours = self / 3600
        let minutes = (self % 3600) / 60
        switch (hours, minutes) {
        case (0, 0):
            return "\(self % 60) sec"
        case (0, _):
            return "\(minutes) min"
        case (_, 0):
            return "\(hours) h"
        default:
            return "\(hours) h \(minutes) min"
        }
    }
}
