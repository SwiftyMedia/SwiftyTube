//
//  YouTubeTranscript.swift
//  SwiftyTube
//
//  Created by 686udjie on 17/10/2026.
//

import Foundation

/// Timedtext parsing. Modern YouTube serves captions as JSON3
/// (`<captionTrack.baseURL>&fmt=json3`) with no PoToken, which is the reliable
/// transcript path; the `get_transcript` endpoint now requires attestation.
public enum YouTubeTranscript: Sendable {
    /// JSON3 body into timed segments.
    ///
    /// Styled uploads draw each cue more than once (one event per outline
    /// pen, same start and text) and pad words with zero-width spaces; a
    /// cue repeating one already kept at the same start is dropped, and
    /// the padding is stripped.
    public static func segments(fromJSON3 data: Data) -> [YouTubeTranscriptSegment] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let events = root["events"] as? [[String: Any]] else { return [] }
        var segments: [YouTubeTranscriptSegment] = []
        var keptAtStart: (start: Int, texts: Set<String>) = (-1, [])
        for event in events {
            guard let segs = event["segs"] as? [[String: Any]] else { continue }
            let text = cleaned(segs.compactMap { $0["utf8"] as? String }.joined())
            guard !text.isEmpty else { continue }
            let start = InnerTubeDecode.intFromStringOrInt(event["tStartMs"]) ?? 0
            if start != keptAtStart.start {
                keptAtStart = (start, [])
            }
            guard keptAtStart.texts.insert(text).inserted else { continue }
            segments.append(YouTubeTranscriptSegment(
                text: text,
                startMilliseconds: start,
                durationMilliseconds: InnerTubeDecode.intFromStringOrInt(event["dDurationMs"])
            ))
        }
        return segments
    }

    /// Drops zero-width characters and the spaces they leave around line
    /// breaks and at the ends.
    private static func cleaned(_ text: String) -> String {
        var text = text.replacingOccurrences(of: "[\u{200B}\u{200C}\u{200D}\u{FEFF}]", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "[ \\t]*\\n[ \\t]*", with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: " {2,}", with: " ", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Appends `&fmt=json3` to a caption track URL, preserving any existing
    /// query string.
    public static func json3URL(from baseURL: String) -> String? {
        guard var components = URLComponents(string: baseURL),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return nil }
        var items = components.queryItems ?? []
        if !items.contains(where: { $0.name == "fmt" }) {
            items.append(URLQueryItem(name: "fmt", value: "json3"))
        }
        components.queryItems = items
        return components.url?.absoluteString
    }
}
