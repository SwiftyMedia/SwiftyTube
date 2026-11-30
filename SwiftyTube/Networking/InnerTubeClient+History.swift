//
//  InnerTubeClient+History.swift
//  SwiftyTube
//
//  Created by 686udjie on 30/11/2026.
//

import Foundation

public extension InnerTubeClient {
    /// Watch history (`FEhistory`). Signed-in only and a main-YouTube
    /// surface — pass a client backed by `.youtube` config. Paginate by
    /// feeding `continuation` back in.
    func history(
        continuation: String? = nil,
        client: YouTubeClient? = nil
    ) async throws -> YouTubeHistoryPage {
        let json = try await browse(
            browseId: YouTubeFeeds.history,
            continuation: continuation,
            client: client
        )
        return YouTubeHistoryParser.page(in: json)
    }

    /// Removes one history row via its "Remove from watch history" feedback
    /// token. Throws `decodingFailed` when the row carried no token.
    func removeFromHistory(
        _ item: YouTubeHistoryItem,
        client: YouTubeClient? = nil
    ) async throws {
        guard let token = item.removeToken, !token.isEmpty else {
            throw InnerTubeError.decodingFailed
        }
        _ = try await feedback(tokens: [token], client: client)
    }

    /// Records a watch in YouTube history without playing: pulls
    /// `videostatsPlaybackUrl` out of `/player` and fires the playback
    /// beacon — the same signal the web player sends on play.
    /// Pass a web client (`.web`/`.webRemix`): stats URLs minted by
    /// mobile clients are accepted but never recorded.
    func recordWatch(
        videoId: String,
        playlistId: String? = nil,
        client: YouTubeClient? = nil
    ) async throws {
        let response = try await playerResponse(
            videoId: videoId, playlistId: playlistId, client: client,
            as: PlayerResponse.self
        )
        guard let tracking = response.playbackTracking?.videostatsPlaybackUrl?.baseUrl else {
            throw InnerTubeError.decodingFailed
        }
        try await registerPlayback(trackingUrl: tracking, playlistId: playlistId, client: client)
    }

    /// YouTube Music watch history (`FEmusic_history`). Signed-in only —
    /// pass a client backed by `.music` config. Rows are grouped into
    /// date sections ("Today", "Last week", ...).
    func musicHistory(
        continuation: String? = nil,
        client: YouTubeClient? = nil
    ) async throws -> YouTubeMusicHistoryPage {
        let json = try await browse(
            browseId: YouTubeFeeds.musicHistory,
            continuation: continuation,
            client: client
        )
        return YouTubeMusicHistoryParser.page(in: json)
    }

    /// Removes one YouTube Music history row via its "Remove from history"
    /// feedback token.
    func removeFromMusicHistory(
        _ item: YouTubeMusicHistoryItem,
        client: YouTubeClient? = nil
    ) async throws {
        guard let token = item.removeToken, !token.isEmpty else {
            throw InnerTubeError.decodingFailed
        }
        _ = try await feedback(tokens: [token], client: client)
    }
}
