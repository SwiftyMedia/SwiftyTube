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
    public static func queue(in page: JSONNode) -> YouTubeMusicQueue {
        var items: [ParsedSong] = []
        var autoplay: [ParsedSong] = []
        for shelf in YouTubeMusicShelfParser.songShelves(in: page) {
            if shelf.title?.lowercased().contains("autoplay") == true {
                autoplay += shelf.songs
            } else {
                items += shelf.songs
            }
        }
        // Older responses keep the rows outside any shelf
        if items.isEmpty {
            page.forEach(["playlistPanelVideoRenderer"]) { row, _ in
                if let song = panelSong(row) { items.append(song) }
                return true
            }
        }
        return YouTubeMusicQueue(items: items, autoplay: autoplay, continuation: page.nextContinuation)
    }

    /// A queue row (`playlistPanelVideoRenderer`); nil without a video id
    static func panelSong(_ row: JSONNode) -> ParsedSong? {
        guard let videoId = row["videoId"]?.string, !videoId.isEmpty else { return nil }
        let byline = row["longBylineText"]?.text ?? row["shortBylineText"]?.text
        let length = row["lengthText"]?.text ?? row["lengthSeconds"]?.text
        return ParsedSong(
            videoId: videoId,
            title: row["title"]?.text ?? "Unknown",
            artists: byline.map { [$0] } ?? [],
            artistIds: [],
            album: nil,
            albumId: nil,
            duration: length.flatMap { DurationFormat.parseClock($0) ?? Int($0) } ?? 0,
            thumbnailUrl: row.thumbnailURL,
            isLiked: false,
            libraryAddToken: nil,
            libraryRemoveToken: nil
        )
    }
}
