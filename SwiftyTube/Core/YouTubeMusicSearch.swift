//
//  YouTubeMusicSearch.swift
//  SwiftyTube
//
//  Created by 686udjie on 30/11/2026.
//

import Foundation

/// YouTube Music `/search` result-type filters. The `params` protobuf is
/// assembled the same way ytmusicapi does it: a fixed prefix, a per-filter
/// bit string, and a spelling-correction trailer.
public enum YouTubeMusicSearchFilter: String, Sendable, Hashable, CaseIterable {
    case songs
    case videos
    case albums
    case artists
    case playlists
    case profiles
    case podcasts
    case episodes

    /// Middle protobuf fragment identifying the result type.
    var paramBits: String {
        switch self {
        case .songs: return "II"
        case .videos: return "IQ"
        case .albums: return "IY"
        case .artists: return "Ig"
        case .playlists: return "Io"
        case .profiles: return "JY"
        case .podcasts: return "JQ"
        case .episodes: return "JI"
        }
    }
}

public extension YouTubeMusicSearchFilter {
    /// Full `params` value for `search(query:params:)`. `ignoreSpelling`
    /// disables YouTube's spelling correction/suggestions (`true` = exact).
    /// Playlists use a different protobuf prefix and ignore the flag's
    /// standard trailer, matching ytmusicapi's special case.
    func searchParams(ignoreSpelling: Bool = true) -> String {
        if self == .playlists {
            let base = "Eg-KAQwIABAAGAAgACgB"
            return ignoreSpelling
                ? base + "MABCAggBagoQBBADEAkQBRAK"
                : base + "MABqChAEEAMQCRAFEAo="
        }
        let spelling = ignoreSpelling
            ? "AWoMEA4QChADEAQQCRAF"
            : "AUICAAFqDBAOEAoQAxAEEAkQBQ=="
        return "EgWKAQ" + paramBits + spelling
    }
}
