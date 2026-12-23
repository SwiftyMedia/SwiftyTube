//
//  YouTubeMusicParsers+Dictionary.swift
//  SwiftyTube
//
//  Created by 686udjie on 23/12/2026.
//

import Foundation

// Every YouTube Music parser for code that still reads `[String: Any]`. Each call reads its input again, so prefer a `JSONNode`

private extension [JSONNode] {
    init(_ items: [[String: Any]]) { self = items.map { .converted($0) } }
    var dictionaries: [[String: Any]] { compactMap(\.dictionary) }
}

@available(*, deprecated, message: "Read the page as a JSONNode")
public extension YouTubeMusicHomeParser {
    static func page(in json: [String: Any]) -> YouTubeMusicHomePage? { page(in: .converted(json)) }
    static func continuation(in json: [String: Any]) -> YouTubeMusicHomePage? { continuation(in: .converted(json)) }
}

@available(*, deprecated, message: "Read the page as a JSONNode")
public extension YouTubeMusicExploreParser {
    static func sections(in json: [String: Any]) -> [YouTubeMusicExploreSection] { sections(in: .converted(json)) }
}

@available(*, deprecated, message: "Read the page as a JSONNode")
public extension YouTubeMusicArtistParser {
    static func biography(in json: [String: Any]) -> String? { biography(in: .converted(json)) }
}

@available(*, deprecated, message: "Read the page as a JSONNode")
public extension YouTubeMusicAlbumParser {
    static func page(in json: [String: Any]) -> YouTubeMusicAlbumPage { page(in: .converted(json)) }
}

@available(*, deprecated, message: "Read the page as a JSONNode")
public extension YouTubeMusicPlaylistParser {
    static func page(firstPage json: [String: Any], rows: [[String: Any]]) -> YouTubeMusicPlaylistPage {
        page(firstPage: .converted(json), songs: songs(inRows: rows))
    }

    static func songs(inRows rows: [[String: Any]]) -> [YouTubeMusicSong] { songs(inRows: [JSONNode](rows)) }
}

@available(*, deprecated, message: "Read the page as a JSONNode")
public extension YouTubeMusicPodcastParser {
    static func page(in json: [String: Any]) -> YouTubeMusicPodcastPage { page(in: .converted(json)) }
    static func episodes(in json: [String: Any]) -> [YouTubeMusicEpisode] { episodes(in: .converted(json)) }
    static func episodesContinuation(in json: [String: Any]) -> String? { episodesContinuation(in: .converted(json)) }
    static func multiRowEpisode(_ row: [String: Any]) -> YouTubeMusicEpisode? { multiRowEpisode(.converted(row)) }
}

@available(*, deprecated, message: "Read the page as a JSONNode")
public extension YouTubeMusicHistoryParser {
    static func page(in json: [String: Any]) -> YouTubeMusicHistoryPage { page(in: .converted(json)) }
}

@available(*, deprecated, message: "Read the page as a JSONNode")
public extension YouTubeMusicQueueParser {
    static func queue(in json: [String: Any]) -> YouTubeMusicQueue { queue(in: .converted(json)) }
}

@available(*, deprecated, message: "Read the page as a JSONNode")
public extension YouTubeMusicSearchParser {
    static func suggestions(in json: [String: Any]) -> [YouTubeMusicSearchSuggestion] { suggestions(in: .converted(json)) }
}

// A player answer only comes as a dictionary
public extension YouTubeMusicWatchParser {
    static func watch(in json: [String: Any]) -> YouTubeMusicWatchInfo? {
        watch(in: .converted(json, only: ["videoDetails", "microformat"]))
    }
}

@available(*, deprecated, message: "Read the page as a JSONNode")
public extension YouTubeMusicShelfParser {
    static func songShelves(in json: [String: Any]) -> [YouTubeMusicSongShelf] { songShelves(in: .converted(json)) }
    static func songs(in json: [String: Any]) -> [ParsedSong] { songs(in: .converted(json)) }
    static func songItems(in json: [String: Any]) -> [[String: Any]] { songItems(in: .converted(json)).dictionaries }
}

@available(*, deprecated, message: "Read the page as a JSONNode")
public extension YouTubeMusicItemParser {
    static func items(in contents: [[String: Any]]) -> [YouTubeMusicItem] { items(in: [JSONNode](contents)) }
    static func twoRowItem(_ card: [String: Any]) -> YouTubeMusicItem? { twoRowItem(.converted(card)) }
    static func song(_ row: [String: Any]) -> YouTubeMusicSong? { song(.converted(row)) }
    static func album(_ card: [String: Any]) -> YouTubeMusicAlbum? { album(.converted(card)) }
    static func artist(_ card: [String: Any]) -> YouTubeMusicArtist? { artist(.converted(card)) }
    static func playlist(_ card: [String: Any]) -> YouTubeMusicPlaylist? { playlist(.converted(card)) }
    static func podcast(_ card: [String: Any]) -> YouTubeMusicPodcast? { podcast(.converted(card)) }
    static func episode(_ row: [String: Any]) -> YouTubeMusicEpisode? { episode(.converted(row)) }
    static func pageType(of row: [String: Any]) -> String? { pageType(of: .converted(row, only: ["navigationEndpoint"])) }
    static func hasWatchEndpoint(_ row: [String: Any]) -> Bool { hasWatchEndpoint(.converted(row, only: ["navigationEndpoint"])) }
    static func isExplicit(_ row: [String: Any]) -> Bool { isExplicit(.converted(row, only: ["badges", "subtitleBadges"])) }
}

@available(*, deprecated, message: "Read the page as a JSONNode")
public extension LibraryBrowseParser {
    static func extractItems(from json: [String: Any]) -> [[String: Any]]? { extractItems(from: .converted(json))?.dictionaries }
    static func extractContinuationToken(from json: [String: Any]) -> String? { extractContinuationToken(from: .converted(json)) }
    static func parseSong(_ item: [String: Any]) -> ParsedSong? { parseSong(.converted(item)) }
    static func parseAlbum(_ item: [String: Any]) -> ParsedAlbum? { parseAlbum(.converted(item)) }
    static func parseArtist(_ item: [String: Any]) -> ParsedArtist? { parseArtist(.converted(item)) }
    static func parsePlaylist(_ item: [String: Any]) -> ParsedPlaylist? { parsePlaylist(.converted(item)) }
    static func parsePodcast(_ item: [String: Any]) -> ParsedPodcast? { parsePodcast(.converted(item)) }
    static func parseSongs(from json: [String: Any]) -> [ParsedSong] { parseSongs(from: .converted(json)) }
    static func parseAlbums(from json: [String: Any]) -> [ParsedAlbum] { parseAlbums(from: .converted(json)) }
    static func parseArtists(from json: [String: Any]) -> [ParsedArtist] { parseArtists(from: .converted(json)) }
    static func parsePlaylists(from json: [String: Any]) -> [ParsedPlaylist] { parsePlaylists(from: .converted(json)) }
    static func parsePodcasts(from json: [String: Any]) -> [ParsedPodcast] { parsePodcasts(from: .converted(json)) }

    static func extractCommunityPlaylists(from json: [String: Any]) -> [ParsedPlaylist] {
        extractCommunityPlaylists(from: .converted(json))
    }
}

@available(*, deprecated, message: "Read the page as a JSONNode")
public extension UploadedLibraryParser {
    static func songs(in json: [String: Any]) -> [UploadedSong] { songs(in: .converted(json)) }
    static func continuationToken(in json: [String: Any]) -> String? { continuationToken(in: .converted(json)) }
}

@available(*, deprecated, message: "Read the page as a JSONNode")
public extension ArtistCredits {
    static func parse(runs: [[String: Any]]) -> [ArtistCredit] { parse(runs: [JSONNode](runs)) }
}

@available(*, deprecated, message: "Read the page as a JSONNode")
public extension YouTubeMusicLyricsParser {
    static func lyricsBrowseId(in watch: [String: Any]) -> String? { lyricsBrowseId(in: .converted(watch)) }
    static func plainLyrics(in page: [String: Any]) -> YouTubeMusicLyrics? { plainLyrics(in: .converted(page)) }
    static func appLyrics(in page: [String: Any]) -> YouTubeMusicLyrics? { appLyrics(in: .converted(page)) }
}

// MARK: - Shared

@available(*, deprecated, message: "Read the page as a JSONNode")
public extension DurationFormat {
    static func parseRendererDuration(_ row: [String: Any]) -> Int { parseRendererDuration(.converted(row)) }
}

@available(*, deprecated, message: "Read the page as a JSONNode")
public extension VideoAvailability {
    static func rowMusicVideoType(_ row: [String: Any]) -> String? {
        rowMusicVideoType(.converted(row, only: ["navigationEndpoint", "flexColumns"]))
    }
}

@available(*, deprecated, message: "Read the page as a JSONNode")
public extension BrowseLens {
    static func sectionList(_ json: [String: Any]) -> [String: Any]? { sectionList(contents(json))?.dictionary }
    static func browseSections(_ json: [String: Any]) -> [[String: Any]]? { browseSections(contents(json))?.dictionaries }
    static func firstBrowseSection(_ json: [String: Any]) -> [String: Any]? { firstBrowseSection(contents(json))?.dictionary }
    static func firstSectionItem(_ json: [String: Any]) -> [String: Any]? { firstSectionItem(contents(json))?.dictionary }
    static func accountNameRuns(_ json: [String: Any]) -> [[String: Any]]? { accountNameRuns(.converted(json))?.dictionaries }
    static func signedInAccount(_ json: [String: Any]) -> SignedInAccount? { signedInAccount(.converted(json)) }

    private static func contents(_ json: [String: Any]) -> JSONNode { .converted(json, only: ["contents"]) }
}
