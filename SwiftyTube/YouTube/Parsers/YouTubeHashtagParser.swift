//
//  YouTubeHashtagParser.swift
//  SwiftyTube
//
//  Created by 686udjie on 10/12/2026.
//

import Foundation

/// A hashtag's page: its videos, and how many there are
public struct YouTubeHashtagPage: Sendable {
    /// "#minecraft"
    public var title: String
    /// "49M videos • 5.8M channels"
    public var statsText: String?
    public var videos: [YouTubeVideo]
    public var continuation: String?

    public init(title: String, statsText: String? = nil, videos: [YouTubeVideo] = [], continuation: String? = nil) {
        self.title = title
        self.statsText = statsText
        self.videos = videos
        self.continuation = continuation
    }
}

/// Hashtag pages: `browse` with `FEhashtag` and the params a resolved `/hashtag/<tag>` link gives
public enum YouTubeHashtagParser: Sendable {
    public static let browseId = "FEhashtag"

    /// The `FEhashtag` params from a `navigation/resolve_url` response
    public static func browseParams(inResolved json: [String: Any]) -> String? {
        guard InnerTubeDecode.string(at: ["endpoint", "browseEndpoint", "browseId"], in: json) == browseId else { return nil }
        return InnerTubeDecode.string(at: ["endpoint", "browseEndpoint", "params"], in: json)
    }

    /// The page's header and first videos; `tag` names it when the header is missing
    public static func page(in json: [String: Any], tag: String) -> YouTubeHashtagPage {
        let header = json["header"] as? [String: Any] ?? [:]
        let title = (InnerTubeDecode.string(at: ["pageHeaderRenderer", "pageTitle"], in: header))
            ?? InnerTubeDecode.runsTextTolerant(InnerTubeDecode.value(at: ["hashtagHeaderRenderer", "hashtag"], in: header))
            ?? "#\(tag)"
        return YouTubeHashtagPage(
            title: title,
            statsText: statsText(in: header),
            videos: YouTubeFeedParser.videos(in: json),
            continuation: YouTubeFeedParser.continuation(in: json)
        )
    }

    private static func statsText(in header: [String: Any]) -> String? {
        let rows = InnerTubeDecode.value(
            at: ["pageHeaderRenderer", "content", "pageHeaderViewModel", "metadata", "contentMetadataViewModel", "metadataRows"],
            in: header
        ) as? [[String: Any]] ?? []
        let parts = rows
            .flatMap { $0["metadataParts"] as? [[String: Any]] ?? [] }
            .compactMap { InnerTubeDecode.string(at: ["text", "content"], in: $0) }
        if !parts.isEmpty { return parts.joined(separator: " • ") }
        return InnerTubeDecode.runsTextTolerant(InnerTubeDecode.value(at: ["hashtagHeaderRenderer", "hashtagInfoText"], in: header))
    }
}
