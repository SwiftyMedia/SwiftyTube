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
    static func searchItems(in json: [String: Any]) -> [YouTubeSearchItem] {
        let root: Any
        if let primary = InnerTubeDecode.dict(at: ["contents", "twoColumnSearchResultsRenderer", "primaryContents"], in: json) {
            root = primary
        } else {
            root = json["onResponseReceivedCommands"] ?? json["contents"] ?? json
        }

        var items: [YouTubeSearchItem] = []
        walk(root) { renderer, key in
            guard key == "itemSectionRenderer",
                  let contents = renderer["contents"] as? [[String: Any]] else { return }
            for entry in contents {
                guard let (entryKey, value) = entry.first(where: { $0.value is [String: Any] }),
                      let entryRenderer = value as? [String: Any],
                      let item = searchItem(entryRenderer, key: entryKey) else { continue }
                items.append(item)
            }
        }
        return items
    }

    private static func searchItem(_ renderer: [String: Any], key: String) -> YouTubeSearchItem? {
        switch key {
        case "videoRenderer", "reelItemRenderer":
            return video(from: renderer, rendererKey: key).map(YouTubeSearchItem.video)
        case "channelRenderer":
            return channel(from: renderer).map(YouTubeSearchItem.channel)
        case "playlistRenderer":
            return playlist(from: renderer).map(YouTubeSearchItem.playlist)
        case "lockupViewModel":
            if let playlist = playlist(fromLockup: renderer) { return .playlist(playlist) }
            return video(fromLockup: renderer).map(YouTubeSearchItem.video)
        case "shortsLockupViewModel":
            return video(fromShortsLockup: renderer).map(YouTubeSearchItem.video)
        case "shelfRenderer", "reelShelfRenderer", "gridShelfViewModel":
            let videos = videos(in: renderer)
            guard !videos.isEmpty else { return nil }
            let title = InnerTubeDecode.runsTextTolerant(renderer["title"])
                ?? InnerTubeDecode.string(at: ["header", "sectionHeaderViewModel", "headline", "content"], in: renderer)
            return .shelf(YouTubeShelf(title: title, videos: videos))
        default:
            return nil
        }
    }

    /// The spelling correction YouTube applied or suggests. Both renderers
    /// carry `correctedQueryEndpoint`; `showingResultsForRenderer` also has
    /// `originalQueryEndpoint` for "Search instead for".
    static func searchCorrection(in json: [String: Any]) -> YouTubeSearchCorrection? {
        var correction: YouTubeSearchCorrection?
        walk(json) { renderer, key in
            guard correction == nil else { return }
            switch key {
            case "didYouMeanRenderer":
                guard let corrected = correctedText(renderer)
                    ?? InnerTubeDecode.string(at: ["endpoint", "searchEndpoint", "query"], in: renderer) else { return }
                correction = YouTubeSearchCorrection(kind: .didYouMean, correctedQuery: corrected)
            case "showingResultsForRenderer":
                let original = InnerTubeDecode.string(at: ["originalQueryEndpoint", "searchEndpoint", "query"], in: renderer)
                    ?? InnerTubeDecode.runsTextTolerant(renderer["originalQuery"])
                    ?? InnerTubeDecode.string(at: ["endpoint", "searchEndpoint", "query"], in: renderer)
                guard let corrected = correctedText(renderer) ?? original else { return }
                correction = YouTubeSearchCorrection(
                    kind: .showingResultsFor, correctedQuery: corrected, originalQuery: original
                )
            default:
                break
            }
        }
        return correction
    }

    private static func correctedText(_ renderer: [String: Any]) -> String? {
        InnerTubeDecode.string(at: ["correctedQueryEndpoint", "searchEndpoint", "query"], in: renderer)
            ?? InnerTubeDecode.runsTextTolerant(renderer["correctedQuery"])
    }
}
