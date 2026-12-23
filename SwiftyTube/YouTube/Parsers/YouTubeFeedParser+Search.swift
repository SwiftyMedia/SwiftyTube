//
//  YouTubeFeedParser+Search.swift
//  SwiftyTube
//
//  Created by 686udjie on 04/12/2026.
//

import Foundation

extension YouTubeFeedParser {
    /// Search entries in page order. Results sit in `itemSectionRenderer`
    /// lists, under `primaryContents` on the first page and under
    /// `appendContinuationItemsAction` on later ones.
    static func searchItems(in page: JSONNode) -> [YouTubeSearchItem] {
        let root = page.at("contents", "twoColumnSearchResultsRenderer", "primaryContents")
            ?? page["onResponseReceivedCommands"] ?? page["contents"] ?? page
        var items: [YouTubeSearchItem] = []
        root.forEach(["itemSectionRenderer"]) { section, _ in
            for entry in section["contents"].elements {
                guard let (name, row) = entry.members.first(where: { $0.value.isObject }),
                      let item = searchItem(row, name: name) else { continue }
                items.append(item)
            }
            return true
        }
        return items
    }

    private static func searchItem(_ row: JSONNode, name: String) -> YouTubeSearchItem? {
        switch name {
        case "videoRenderer", "reelItemRenderer":
            return video(from: row, isReel: name == "reelItemRenderer").map(YouTubeSearchItem.video)
        case "channelRenderer":
            return channel(from: row).map(YouTubeSearchItem.channel)
        case "playlistRenderer":
            return playlist(from: row).map(YouTubeSearchItem.playlist)
        case "lockupViewModel":
            if let playlist = playlist(fromLockup: row) { return .playlist(playlist) }
            return video(fromLockup: row).map(YouTubeSearchItem.video)
        case "shortsLockupViewModel":
            return video(fromShortsLockup: row).map(YouTubeSearchItem.video)
        case "shelfRenderer", "reelShelfRenderer", "gridShelfViewModel":
            let videos = videos(in: row)
            guard !videos.isEmpty else { return nil }
            let title = row["title"]?.text ?? row.at("header", "sectionHeaderViewModel", "headline", "content")?.string
            return .shelf(YouTubeShelf(title: title, videos: videos))
        default:
            return nil
        }
    }

    /// The spelling correction YouTube applied or suggests. Both renderers
    /// carry `correctedQueryEndpoint`; `showingResultsForRenderer` also has
    /// `originalQueryEndpoint` for "Search instead for".
    static func searchCorrection(in page: JSONNode) -> YouTubeSearchCorrection? {
        var correction: YouTubeSearchCorrection?
        page.forEach(["didYouMeanRenderer", "showingResultsForRenderer"]) { row, name in
            let corrected = row.at("correctedQueryEndpoint", "searchEndpoint", "query")?.string ?? row["correctedQuery"]?.text
            let linked = row.at("endpoint", "searchEndpoint", "query")?.string
            if name == 0 {
                correction = (corrected ?? linked).map { YouTubeSearchCorrection(kind: .didYouMean, correctedQuery: $0) }
            } else {
                let original = row.at("originalQueryEndpoint", "searchEndpoint", "query")?.string ?? row["originalQuery"]?.text ?? linked
                correction = (corrected ?? original).map {
                    YouTubeSearchCorrection(kind: .showingResultsFor, correctedQuery: $0, originalQuery: original)
                }
            }
            return correction == nil
        }
        return correction
    }
}
