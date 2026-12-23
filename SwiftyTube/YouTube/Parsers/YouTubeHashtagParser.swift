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
    public static func browseParams(inResolved json: JSONNode) -> String? {
        let endpoint = json.at("endpoint", "browseEndpoint")
        return endpoint?["browseId"]?.string == browseId ? endpoint?["params"]?.string : nil
    }

    /// The page's header and first videos; `tag` names it when the header is missing
    public static func page(in page: JSONNode, tag: String) -> YouTubeHashtagPage {
        let header = page["header"], older = header?["hashtagHeaderRenderer"]
        return YouTubeHashtagPage(
            title: header?.at("pageHeaderRenderer", "pageTitle")?.string ?? older?["hashtag"]?.text ?? "#\(tag)",
            statsText: header.flatMap(statsText) ?? older?["hashtagInfoText"]?.text,
            videos: YouTubeFeedParser.videos(in: page),
            continuation: YouTubeFeedParser.continuation(in: page)
        )
    }

    private static func statsText(in header: JSONNode) -> String? {
        let parts = header
            .at("pageHeaderRenderer", "content", "pageHeaderViewModel", "metadata", "contentMetadataViewModel", "metadataRows")
            .elements.flatMap { $0["metadataParts"].elements }.compactMap { $0.at("text", "content")?.string }
        return parts.isEmpty ? nil : parts.joined(separator: " • ")
    }
}
