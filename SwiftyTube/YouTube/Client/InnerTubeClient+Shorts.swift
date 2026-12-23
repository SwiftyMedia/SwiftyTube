//
//  InnerTubeClient+Shorts.swift
//  SwiftyTube
//
//  Created by 686udjie on 28/11/2026.
//

import Foundation

extension InnerTubeClient {
    /// The Shorts feed (`reel/reel_watch_sequence`). Without a token it starts
    /// a fresh sequence; a fresh sequence holds only a single Short, so when
    /// the first page is tiny the real feed's continuation is fetched and
    /// merged automatically.
    public func shorts(
        continuation: String? = nil,
        client: YouTubeClient? = nil
    ) async throws -> YouTubeShortsPage {
        let body: [String: Any] = [
            "context": contextDict(client: client, locale: nil),
            "sequenceParams": continuation ?? "CA8%3D"
        ]
        let page = YouTubeFeedParser.shortsSequence(
            in: try await postNode(endpoint: "reel/reel_watch_sequence", body: body, client: client)
        )
        guard continuation == nil,
              page.videoIds.count <= 3,
              let next = page.continuation else {
            return page
        }
        let more = try await shorts(continuation: next, client: client)
        var ids = page.videoIds
        var videos = page.videos
        var seenIds = Set(ids)
        var seenVideos = Set(videos.map(\.videoId))
        for id in more.videoIds where seenIds.insert(id).inserted {
            ids.append(id)
        }
        for video in more.videos where seenVideos.insert(video.videoId).inserted {
            videos.append(video)
        }
        return YouTubeShortsPage(videoIds: ids, videos: videos, continuation: more.continuation)
    }
}
