//
//  YouTubeMusicQueueParser.swift
//  SwiftyTube
//
//  Created by 686udjie on 30/11/2026.
//

import Foundation

/// Parsed `music/get_queue` response: the "Up next" queue plus the
/// autoplay shelf YouTube Music appends.
public struct YouTubeMusicQueue: Sendable, Hashable {
    /// Queue rows in playback order.
    public var items: [ParsedSong]
    /// Autoplay/radio continuation rows (may overlap the tail of `items`).
    public var autoplay: [ParsedSong]
    /// Continuation token for paginating the queue, when present.
    public var continuation: String?

    public init(items: [ParsedSong], autoplay: [ParsedSong], continuation: String? = nil) {
        self.items = items
        self.autoplay = autoplay
        self.continuation = continuation
    }
}

/// Parses `music/get_queue` responses into the queue/autoplay split.
/// Shelf traversal lives in `YouTubeMusicShelfParser`; this type only
/// partitions shelves by title and normalizes `playlistPanelVideoRenderer`
/// rows sitting outside shelves.
public enum YouTubeMusicQueueParser: Sendable {
    public static func queue(in json: [String: Any]) -> YouTubeMusicQueue {
        var items: [ParsedSong] = []
        var autoplay: [ParsedSong] = []
        for shelf in YouTubeMusicShelfParser.songShelves(in: json) {
            if shelf.title?.lowercased().contains("autoplay") == true {
                autoplay.append(contentsOf: shelf.songs)
            } else {
                items.append(contentsOf: shelf.songs)
            }
        }
        // Panel-shaped rows that sit outside shelves (older response shape).
        if items.isEmpty {
            YouTubeFeedParser.walk(json) { renderer, key in
                guard key == "playlistPanelVideoRenderer",
                      let song = panelSong(renderer) else { return }
                items.append(song)
            }
        }
        return YouTubeMusicQueue(
            items: items,
            autoplay: autoplay,
            continuation: InnerTubeDecode.continuationToken(in: json)
        )
    }

    /// `playlistPanelVideoRenderer` → `ParsedSong`. Shared with the shelf
    /// parser for queue-shaped rows.
    static func panelSong(_ renderer: [String: Any]) -> ParsedSong? {
        guard let videoId = renderer["videoId"] as? String, !videoId.isEmpty else { return nil }
        let title = InnerTubeJSON.runsText(renderer["title"] as? [String: Any]) ?? "Unknown"
        let byline = InnerTubeJSON.runsText(renderer["longBylineText"] as? [String: Any])
            ?? InnerTubeJSON.runsText(renderer["shortBylineText"] as? [String: Any])
        let length = InnerTubeJSON.runsText(renderer["lengthText"] as? [String: Any])
            ?? InnerTubeJSON.runsText(renderer["lengthSeconds"] as? [String: Any])
        let thumbnail = renderer["thumbnail"] as? [String: Any]
        let thumbs = (thumbnail?["thumbnails"] as? [[String: Any]])
            ?? ((thumbnail?["musicThumbnailRenderer"] as? [String: Any])?["thumbnail"]
                as? [String: Any])?["thumbnails"] as? [[String: Any]]
        return ParsedSong(
            videoId: videoId,
            title: title,
            artists: byline.map { [$0] } ?? [],
            artistIds: [],
            album: nil,
            albumId: nil,
            duration: length.flatMap { DurationFormat.parseClock($0) ?? Int($0) } ?? 0,
            thumbnailUrl: InnerTubeJSON.lastThumbnailURL(thumbs),
            isLiked: false,
            libraryAddToken: nil,
            libraryRemoveToken: nil
        )
    }
}
