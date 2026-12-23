//
//  PlaybackQuality.swift
//  SwiftyTube
//
//  Created by 686udjie on 03/10/2026.
//

import Foundation

/// Streaming quality preference.
public enum AudioQuality: String, Sendable, Hashable, Identifiable, CaseIterable, Codable {
    case auto
    case high
    case medium
    case low

    public var id: String { rawValue }
}

/// Download quality preference.
public enum DownloadQuality: String, Sendable, Hashable, Identifiable, CaseIterable, Codable {
    case auto
    case high
    case standard

    public var id: String { rawValue }
}

/// Video resolution preference for the muxed stream. `.auto` picks the best.
public enum VideoQuality: String, Sendable, Hashable, Identifiable, CaseIterable, Codable {
    case auto
    case p2160
    case p1440
    case p1080
    case p720
    case p480
    case p360
    case p240

    public var id: String { rawValue }

    /// Target height in pixels, or nil for `.auto`.
    public var height: Int? {
        switch self {
        case .auto: return nil
        case .p2160: return 2160
        case .p1440: return 1440
        case .p1080: return 1080
        case .p720: return 720
        case .p480: return 480
        case .p360: return 360
        case .p240: return 240
        }
    }

    /// The "p" YouTube gives a picture of this size: 2160 for 3840x1600, 1080 for a vertical 1080x1920
    public static func resolution(width: Int, height: Int) -> Int {
        // Sizes past any real video are clamped, so hostile values can't overflow
        let sides = [width, height].map { min(max($0, 0), 100_000) }.sorted()
        let size = max(sides[0], sides[1] * 9 / 16)
        // Cinema 4K is 4096x2160, still 2160p
        return [144, 240, 360, 480, 720, 1080, 1440, 2160, 4320].first { abs(size - $0) * 100 <= $0 * 7 } ?? size
    }
}

/// A video codec, read from a format's or playlist's codec string
public enum VideoCodec: String, Sendable, Hashable, CaseIterable, Codable {
    case h264
    case vp9
    case av1

    public init?(codecString: String) {
        let text = codecString.lowercased()
        if text.contains("avc") {
            self = .h264
        } else if text.contains("vp9") || text.contains("vp09") {
            self = .vp9
        } else if text.contains("av01") {
            self = .av1
        } else {
            return nil
        }
    }
}
