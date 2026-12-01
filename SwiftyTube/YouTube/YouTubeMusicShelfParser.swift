//
//  YouTubeMusicShelfParser.swift
//  SwiftyTube
//
//  Created by 686udjie on 30/11/2026.
//

import Foundation

/// A titled `musicShelfRenderer` section — e.g. "Songs", "Albums",
/// "Appears On" on an artist page, or the tracklist shelf on an album page.
public struct YouTubeMusicSongShelf: Sendable, Hashable {
    /// Shelf heading ("Songs", "Albums", ...); nil when untitled.
    public var title: String?
    public var songs: [ParsedSong]

    public init(title: String?, songs: [ParsedSong]) {
        self.title = title
        self.songs = songs
    }
}

/// Extracts song shelves from YouTube Music browse pages (artist, album,
/// playlist, podcast show). Each `musicShelfRenderer` becomes one
/// `YouTubeMusicSongShelf`; rows parse through `LibraryBrowseParser` so
/// shelf songs get the same `ParsedSong` shape as library rows.
public enum YouTubeMusicShelfParser: Sendable {
    /// All song-bearing shelves in document order.
    public static func songShelves(in json: [String: Any]) -> [YouTubeMusicSongShelf] {
        var shelves: [YouTubeMusicSongShelf] = []
        YouTubeFeedParser.walk(json) { renderer, key in
            guard key == "musicShelfRenderer" else { return }
            let songs = shelfSongs(renderer)
            guard !songs.isEmpty else { return }
            shelves.append(YouTubeMusicSongShelf(
                title: shelfTitle(renderer),
                songs: songs
            ))
        }
        return shelves
    }

    /// Flattened songs across every shelf (album tracklists, artist "Songs").
    public static func songs(in json: [String: Any]) -> [ParsedSong] {
        songShelves(in: json).flatMap(\.songs)
    }

    /// Raw song-row dicts (`musicResponsiveListItemRenderer` /
    /// `playlistPanelVideoRenderer` wrappers) across every shelf, in
    /// document order. Album/artist shelves use `musicTwoRowItemRenderer`
    /// and are excluded. For apps that keep their own row parser instead
    /// of `ParsedSong`.
    public static func songItems(in json: [String: Any]) -> [[String: Any]] {
        var items: [[String: Any]] = []
        YouTubeFeedParser.walk(json) { renderer, key in
            guard key == "musicShelfRenderer" else { return }
            for item in shelfItemDicts(renderer)
            where item["musicResponsiveListItemRenderer"] != nil
                || item["playlistPanelVideoRenderer"] != nil {
                items.append(item)
            }
        }
        return items
    }

    private static func shelfTitle(_ renderer: [String: Any]) -> String? {
        if let title = renderer["title"] as? [String: Any] {
            return InnerTubeJSON.runsText(title)
        }
        if let title = renderer["title"] as? String, !title.isEmpty { return title }
        let header = renderer["header"] as? [String: Any]
        let shelfHeader = header?["musicShelfHeaderRenderer"] as? [String: Any]
            ?? renderer["musicShelfHeaderRenderer"] as? [String: Any]
        if let title = shelfHeader?["title"] as? [String: Any] {
            return InnerTubeJSON.runsText(title)
        }
        return shelfHeader?["title"] as? String
    }

    /// Item dicts inside a shelf's `content.musicShelfContentsRenderer`
    /// (new shape) or top-level `contents` (old shape).
    static func shelfItemDicts(_ renderer: [String: Any]) -> [[String: Any]] {
        let contents = (renderer["content"] as? [String: Any])?["musicShelfContentsRenderer"]
            as? [String: Any]
        return [
            contents?["contents"] as? [[String: Any]],
            renderer["contents"] as? [[String: Any]]
        ].compactMap { $0 }.flatMap { $0 }
    }

    private static func shelfSongs(_ renderer: [String: Any]) -> [ParsedSong] {
        var songs: [ParsedSong] = []
        for item in shelfItemDicts(renderer) {
            if let song = LibraryBrowseParser.parseSong(item) {
                songs.append(song)
            } else if let panel = item["playlistPanelVideoRenderer"] as? [String: Any],
                      let song = YouTubeMusicQueueParser.panelSong(panel) {
                songs.append(song)
            }
        }
        return songs
    }
}
