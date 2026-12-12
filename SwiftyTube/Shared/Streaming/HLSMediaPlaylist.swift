//
//  HLSMediaPlaylist.swift
//  SwiftyTube
//
//  Created by 686udjie on 12/12/2026.
//

import Foundation

/// A live HLS media playlist split into its header and segments, numbered by media sequence
public struct HLSMediaPlaylist: Sendable, Equatable {
    public struct Segment: Sendable, Equatable {
        public let sequence: Int
        /// Tags that belong to this segment, such as `#EXTINF` and `#EXT-X-PROGRAM-DATE-TIME`
        public let tags: [String]
        /// Absolute URL
        public let uri: String
        public let duration: Double
    }

    /// Playlist-wide tags, without `#EXTM3U`, the media sequence and the end marker
    public var header: [String]
    public var segments: [Segment]
    /// The stream has finished (`#EXT-X-ENDLIST`)
    public var hasEnded: Bool
    public var targetDuration: Double

    /// Tags that describe the segment after them rather than the whole playlist
    private static let segmentTagPrefixes = [
        "#EXTINF", "#EXT-X-PROGRAM-DATE-TIME", "#EXT-X-DISCONTINUITY:", "#EXT-X-BYTERANGE", "#EXT-X-GAP", "#EXT-X-BITRATE"
    ]

    /// Nil when the text isn't a media playlist with segments
    public init?(_ text: String, baseURL: URL) {
        var header: [String] = []
        var segments: [Segment] = []
        var pending: [String] = []
        var firstSequence = 0
        var hasEnded = false
        var targetDuration: Double = 0
        var duration: Double = 0
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line == "#EXTM3U" { continue }
            if line.hasPrefix("#EXT-X-MEDIA-SEQUENCE:") {
                firstSequence = Int(line.dropFirst("#EXT-X-MEDIA-SEQUENCE:".count)) ?? 0
            } else if line == "#EXT-X-ENDLIST" {
                hasEnded = true
            } else if line.hasPrefix("#") {
                if line.hasPrefix("#EXT-X-TARGETDURATION:") {
                    targetDuration = Double(line.dropFirst("#EXT-X-TARGETDURATION:".count)) ?? 0
                }
                if line.hasPrefix("#EXTINF:") {
                    duration = Double(line.dropFirst("#EXTINF:".count).prefix { $0 != "," }) ?? 0
                }
                let isSegmentTag = line == "#EXT-X-DISCONTINUITY" || Self.segmentTagPrefixes.contains { line.hasPrefix($0) }
                if segments.isEmpty, pending.isEmpty, !isSegmentTag {
                    header.append(line)
                } else {
                    pending.append(line)
                }
            } else {
                let uri = URL(string: line, relativeTo: baseURL)?.absoluteString ?? line
                segments.append(Segment(sequence: firstSequence + segments.count, tags: pending, uri: uri, duration: duration))
                pending = []
                duration = 0
            }
        }
        guard !segments.isEmpty else { return nil }
        self.header = header
        self.segments = segments
        self.hasEnded = hasEnded
        self.targetDuration = targetDuration > 0 ? targetDuration : segments.map(\.duration).max() ?? 1
    }

    /// How far back the playlist goes, and its average segment length
    public var window: HLSLiveWindow {
        let total = segments.reduce(0) { $0 + $1.duration }
        return HLSLiveWindow(seconds: total, segmentSeconds: total / Double(segments.count))
    }

    /// The segment `seconds` behind the newest, counting whole segments; three back at least, as FFmpeg starts
    public func sequence(behindLive seconds: Double) -> Int {
        var covered: Double = 0
        var index = segments.count - 1
        while index > 0, covered < seconds || segments.count - index < 3 {
            covered += segments[index].duration
            index -= 1
        }
        return segments[index].sequence
    }

    /// The playlist from segment `first` on, each segment's URI given by `uri`
    public func text(from first: Int, uri: (Segment) -> String) -> String {
        let kept = segments.filter { $0.sequence >= first }
        var lines = ["#EXTM3U"] + header
        lines.append("#EXT-X-MEDIA-SEQUENCE:\(kept.first?.sequence ?? first)")
        for segment in kept {
            lines += segment.tags
            lines.append(uri(segment))
        }
        if hasEnded { lines.append("#EXT-X-ENDLIST") }
        return lines.joined(separator: "\n") + "\n"
    }
}
