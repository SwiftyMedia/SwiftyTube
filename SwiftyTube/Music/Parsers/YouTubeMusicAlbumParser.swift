//
//  YouTubeMusicAlbumParser.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation

/// Parses an album browse response (`MPREb_…`) into its header and tracks
public enum YouTubeMusicAlbumParser: Sendable {
    /// Header from the responsive header, else the legacy detail header; tracks from the playlist or song shelves
    public static func page(in json: [String: Any]) -> YouTubeMusicAlbumPage {
        var page = YouTubeMusicAlbumPage()
        let firstTabSection = BrowseLens.firstSectionItem(json)

        if let header = firstTabSection?["musicResponsiveHeaderRenderer"] as? [String: Any] {
            applyResponsiveHeader(header, to: &page)
        }
        if page.title == nil,
           let header = InnerTubeDecode.dict(at: ["header", "musicDetailHeaderRenderer"], in: json) {
            applyDetailHeader(header, to: &page)
        }

        // Canonical URL is `…/playlist?list=OLAK5uy_…`
        if page.playlistId == nil,
           let url = InnerTubeDecode.string(at: ["microformat", "microformatDataRenderer", "urlCanonical"], in: json),
           let list = URLComponents(string: url)?.queryItems?.first(where: { $0.name == "list" })?.value {
            page.playlistId = list
        }

        page.songs = songs(in: json, firstTabSection: firstTabSection, header: page)
        if page.songCount == 0 { page.songCount = page.songs.count }
        return page
    }

    private static func applyResponsiveHeader(_ header: [String: Any], to page: inout YouTubeMusicAlbumPage) {
        page.title = InnerTubeJSON.runsText(header["title"] as? [String: Any])
        if let runs = InnerTubeDecode.array(at: ["straplineTextOne", "runs"], in: header) {
            page.artists = ArtistCredits.parse(runs: runs)
        }
        if page.artists.isEmpty, let runs = InnerTubeDecode.array(at: ["subtitle", "runs"], in: header) {
            page.artists = ArtistCredits.parse(runs: runs)
        }
        applySecondSubtitle(header, to: &page)
        page.thumbnailUrl = InnerTubeJSON.musicThumbnailURL(header)
    }

    private static func applyDetailHeader(_ header: [String: Any], to page: inout YouTubeMusicAlbumPage) {
        page.title = InnerTubeJSON.runsText(header["title"] as? [String: Any]) ?? page.title
        if let runs = InnerTubeDecode.array(at: ["subtitle", "runs"], in: header) {
            page.artists += ArtistCredits.parse(runs: runs)
        }
        applySecondSubtitle(header, to: &page)
        if page.thumbnailUrl == nil { page.thumbnailUrl = InnerTubeJSON.musicThumbnailURL(header) }

        // The play menu item carries the album's playlist
        for item in InnerTubeDecode.array(at: ["menu", "menuRenderer", "items"], in: header) ?? [] {
            if let playlistId = InnerTubeDecode.string(
                at: ["menuNavigationItemRenderer", "navigationEndpoint", "watchEndpoint", "playlistId"],
                in: item
            ) {
                page.playlistId = playlistId
            }
        }
    }

    /// Year, track count and clock length from "2024 • 12 songs • 45:30"
    private static func applySecondSubtitle(_ header: [String: Any], to page: inout YouTubeMusicAlbumPage) {
        for run in InnerTubeDecode.array(at: ["secondSubtitle", "runs"], in: header) ?? [] {
            guard let text = run["text"] as? String else { continue }
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            if let year = YouTubeMusicItemParser.bareYear(trimmed) {
                page.year = year
            } else if trimmed.contains("song") || trimmed.contains("Song")
                        || trimmed.contains("track") || trimmed.contains("Track") {
                if let count = firstNumber(in: trimmed) { page.songCount = count }
            } else if trimmed.contains(":") {
                page.duration = DurationFormat.parseClock(trimmed) ?? 0
            }
        }
    }

    /// Tracks of a two-column page's secondary column (else its first tab section), or of every single-column section
    private static func songs(in json: [String: Any], firstTabSection: [String: Any]?, header: YouTubeMusicAlbumPage) -> [YouTubeMusicSong] {
        var shelves: [[String: Any]] = []
        if let twoColumn = InnerTubeDecode.dict(at: ["contents", "twoColumnBrowseResultsRenderer"], in: json) {
            shelves = InnerTubeDecode.array(at: ["secondaryContents", "sectionListRenderer", "contents"], in: twoColumn) ?? []
            let songs = shelves.flatMap { shelfSongs($0, header: header) }
            if songs.isEmpty, let firstTabSection {
                return shelfSongs(firstTabSection, header: header)
            }
            return songs
        }
        shelves = BrowseLens.browseSections(json) ?? []
        return shelves.flatMap { shelfSongs($0, header: header) }
    }

    /// Track rows leave out the artwork, artists and album the header shows, so they take the album's
    private static func shelfSongs(_ section: [String: Any], header: YouTubeMusicAlbumPage) -> [YouTubeMusicSong] {
        // An item section wraps its shelves one level deeper
        if let inner = InnerTubeDecode.array(at: ["itemSectionRenderer", "contents"], in: section) {
            return inner.flatMap { shelfSongs($0, header: header) }
        }
        // Music shelves may nest rows in `content.musicShelfContentsRenderer`
        let rows = InnerTubeDecode.array(at: ["musicPlaylistShelfRenderer", "contents"], in: section)
            ?? (section["musicShelfRenderer"] as? [String: Any]).map(YouTubeMusicShelfParser.shelfItemDicts)
            ?? []
        return rows.compactMap { row in
            guard let renderer = row["musicResponsiveListItemRenderer"] as? [String: Any],
                  var song = YouTubeMusicItemParser.song(renderer) else { return nil }
            if song.thumbnailUrl == nil { song.thumbnailUrl = header.thumbnailUrl }
            if song.artists.isEmpty { song.artists = header.artists }
            if song.album == nil { song.album = header.title }
            return song
        }
    }

    /// Separators YouTube localises digit groups with ("1,234", "1.234", "1 234", "1’234")
    private static let groupSeparators: Set<Character> = [",", ".", " ", "\u{00A0}", "\u{202F}", "'", "\u{2019}"]

    /// First whole number in a header segment, digit groups joined ("12 songs" -> 12, "1,234 songs" -> 1234); nil on overflow
    static func firstNumber(in text: String) -> Int? {
        let chars = Array(text)
        func isDigit(_ index: Int) -> Bool { chars.indices.contains(index) && chars[index].isASCII && chars[index].isWholeNumber }
        guard var index = chars.indices.first(where: isDigit) else { return nil }
        var digits = ""
        while chars.indices.contains(index) {
            if isDigit(index) {
                digits.append(chars[index])
            } else if !(groupSeparators.contains(chars[index]) && isDigit(index + 1)) {
                break
            }
            index += 1
        }
        return Int(digits)
    }
}
