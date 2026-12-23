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
    public static func page(in page: JSONNode) -> YouTubeHistoryPage {
        var items: [YouTubeHistoryItem] = []
        var seen = Set<String>()
        page.forEach(["lockupViewModel", "shortsLockupViewModel"]) { row, name in
            let isShort = name == 1
            guard let video = isShort ? YouTubeFeedParser.video(fromShortsLockup: row) : YouTubeFeedParser.video(fromLockup: row),
                  seen.insert(video.videoId).inserted else { return true }
            items.append(YouTubeHistoryItem(video: video, removeToken: isShort ? nil : removeToken(in: row)))
            return true
        }
        if items.isEmpty {
            // Older layouts render rows as plain video renderers.
            items = YouTubeFeedParser.videos(in: page).map { YouTubeHistoryItem(video: $0) }
        }
        return YouTubeHistoryPage(items: items, continuation: YouTubeFeedParser.continuation(in: page))
    }

    /// The row menu is a `showSheetCommand` whose `listItemViewModel`s carry
    /// commands; match by title so menu reordering doesn't break the lookup.
    /// In another language the title says nothing, so then it's the only item
    /// that gives feedback.
    static func removeToken(in lockup: JSONNode) -> String? {
        let items = lockup.at(
            "metadata", "lockupMetadataViewModel", "menuButton", "buttonViewModel",
            "onTap", "innertubeCommand", "showSheetCommand", "panelLoadingStrategy",
            "inlineContent", "sheetViewModel", "content", "listViewModel", "listItems"
        ).elements.compactMap { $0["listItemViewModel"] }
        func token(of item: JSONNode) -> String? {
            item.at(
                "rendererContext", "commandContext", "onTap", "innertubeCommand", "feedbackEndpoint", "feedbackToken"
            )?.string
        }
        let remove = items.first {
            guard let title = $0.at("title", "content")?.string else { return false }
            return title.localizedCaseInsensitiveContains("remove") && title.localizedCaseInsensitiveContains("history")
        }
        if let remove { return token(of: remove) }
        let tokens = items.compactMap(token)
        return tokens.count == 1 ? tokens[0] : nil
    }
}
