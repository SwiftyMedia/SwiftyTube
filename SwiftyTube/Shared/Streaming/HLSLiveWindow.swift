//
//  HLSLiveWindow.swift
//  SwiftyTube
//
//  Created by 686udjie on 12/12/2026.
//

import Foundation

/// How far back a live stream can be rewound: YouTube lists its whole DVR window in each variant's media playlist
public struct HLSLiveWindow: Sendable, Equatable {
    /// Every listed segment together; an hour on most streams, a few seconds where rewinding is off
    public var seconds: Double
    /// One segment's average length, the step `live_start_index` counts in
    public var segmentSeconds: Double

    public init(seconds: Double, segmentSeconds: Double) {
        self.seconds = seconds
        self.segmentSeconds = segmentSeconds
    }

    /// Reads a media playlist's `#EXTINF` durations; nil when it lists none
    public static func parse(_ playlist: String) -> HLSLiveWindow? {
        var total: Double = 0
        var count = 0
        for rawLine in playlist.split(whereSeparator: \.isNewline) where rawLine.hasPrefix("#EXTINF:") {
            let value = rawLine.dropFirst("#EXTINF:".count).prefix { $0 != "," }
            guard let duration = Double(value.trimmingCharacters(in: .whitespaces)), duration > 0 else { continue }
            total += duration
            count += 1
        }
        guard count > 0 else { return nil }
        return HLSLiveWindow(seconds: total, segmentSeconds: total / Double(count))
    }
}
