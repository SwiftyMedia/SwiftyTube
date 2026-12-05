//
//  InnerTubeClient+MusicHistory.swift
//  SwiftyTube
//
//  Created by 686udjie on 30/11/2026.
//

import Foundation

public extension InnerTubeClient {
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
