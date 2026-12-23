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
    /// Every shelf with songs, in page order
    public static func songShelves(in page: JSONNode) -> [YouTubeMusicSongShelf] {
        shelves(in: page).compactMap { shelf in
            let songs = shelfItems(shelf).compactMap { item in
                LibraryBrowseParser.parseSong(item) ?? item["playlistPanelVideoRenderer"].flatMap(YouTubeMusicQueueParser.panelSong)
            }
            return songs.isEmpty ? nil : YouTubeMusicSongShelf(title: shelfTitle(shelf), songs: songs)
        }
    }

    /// The songs of every shelf, such as an album's tracks or an artist's "Songs"
    public static func songs(in page: JSONNode) -> [ParsedSong] {
        songShelves(in: page).flatMap(\.songs)
    }

    /// The song rows of every shelf in page order, for apps with a row parser of their own; album and artist cards are left out
    public static func songItems(in page: JSONNode) -> [JSONNode] {
        shelves(in: page).flatMap(shelfItems).filter {
            $0["musicResponsiveListItemRenderer"] != nil || $0["playlistPanelVideoRenderer"] != nil
        }
    }

    private static func shelves(in page: JSONNode) -> [JSONNode] {
        var shelves: [JSONNode] = []
        page.forEach(["musicShelfRenderer"]) { shelf, _ in
            shelves.append(shelf)
            return true
        }
        return shelves
    }

    private static func shelfTitle(_ shelf: JSONNode) -> String? {
        if let title = shelf["title"], title.string != "" { return title.text }
        return (shelf.at("header", "musicShelfHeaderRenderer") ?? shelf["musicShelfHeaderRenderer"])?["title"]?.text
    }

    /// A shelf's rows, in `content.musicShelfContentsRenderer` or right under it
    static func shelfItems(_ shelf: JSONNode) -> [JSONNode] {
        Array(shelf.at("content", "musicShelfContentsRenderer", "contents").elements) + shelf["contents"].elements
    }
}
