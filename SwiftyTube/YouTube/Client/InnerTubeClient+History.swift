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
    /// feeding `continuation` back in. With `query`, only what matches it, as
    /// the history page's own search finds.
    func history(
        query: String? = nil,
        continuation: String? = nil,
        client: YouTubeClient? = nil
    ) async throws -> YouTubeHistoryPage {
        let page = try await browseNode(
            browseId: YouTubeFeeds.history,
            query: continuation == nil ? query : nil,
            continuation: continuation,
            client: client
        )
        return YouTubeHistoryParser.page(in: page)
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
}
