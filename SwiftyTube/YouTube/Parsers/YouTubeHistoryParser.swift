//
//  YouTubeHistoryParser.swift
//  SwiftyTube
//
//  Created by 686udjie on 30/11/2026.
//

import Foundation

/// Parsers for the `FEhistory` browse response.
public enum YouTubeHistoryParser: Sendable {
    /// History rows in document order. Long-form rows are `lockupViewModel`s
    /// (carrying the "Remove from watch history" `feedback` token); watched
    /// Shorts arrive as `shortsLockupViewModel`s without one.
    public static func page(in json: [String: Any]) -> YouTubeHistoryPage {
        var items: [YouTubeHistoryItem] = []
        var seen = Set<String>()
        YouTubeFeedParser.walk(json) { renderer, key in
            let video: YouTubeVideo?
            var token: String?
            switch key {
            case "lockupViewModel":
                video = YouTubeFeedParser.video(fromLockup: renderer)
                token = video == nil ? nil : removeToken(in: renderer)
            case "shortsLockupViewModel":
                video = YouTubeFeedParser.video(fromShortsLockup: renderer)
            default:
                video = nil
            }
            guard let video, seen.insert(video.videoId).inserted else { return }
            items.append(YouTubeHistoryItem(video: video, removeToken: token))
        }
        if items.isEmpty {
            // Older layouts render rows as plain video renderers.
            items = YouTubeFeedParser.videos(in: json).map { YouTubeHistoryItem(video: $0) }
        }
        return YouTubeHistoryPage(
            items: items,
            continuation: YouTubeFeedParser.continuation(in: json)
        )
    }

    /// The row menu is a `showSheetCommand` whose `listItemViewModel`s carry
    /// commands; match by title so menu reordering doesn't break the lookup.
    /// In another language the title says nothing, so then it's the only item
    /// that gives feedback.
    static func removeToken(in lockup: [String: Any]) -> String? {
        let items = InnerTubeDecode.array(
            at: ["metadata", "lockupMetadataViewModel", "menuButton", "buttonViewModel",
                 "onTap", "innertubeCommand", "showSheetCommand", "panelLoadingStrategy",
                 "inlineContent", "sheetViewModel", "content", "listViewModel", "listItems"],
            in: lockup
        ) ?? []
        func token(of item: [String: Any]) -> String? {
            InnerTubeDecode.string(
                at: ["listItemViewModel", "rendererContext", "commandContext", "onTap",
                     "innertubeCommand", "feedbackEndpoint", "feedbackToken"], in: item)
        }
        for item in items {
            guard let title = InnerTubeDecode.string(
                at: ["listItemViewModel", "title", "content"], in: item),
                title.localizedCaseInsensitiveContains("remove"),
                title.localizedCaseInsensitiveContains("history")
            else { continue }
            return token(of: item)
        }
        let tokens = items.compactMap(token)
        return tokens.count == 1 ? tokens[0] : nil
    }
}
