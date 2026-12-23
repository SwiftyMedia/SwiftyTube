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
    public static func page(in json: JSONNode) -> YouTubeMusicAlbumPage {
        var page = YouTubeMusicAlbumPage()
        let firstTabSection = BrowseLens.firstSectionItem(json)

        if let header = firstTabSection?["musicResponsiveHeaderRenderer"] {
            applyResponsiveHeader(header, to: &page)
        }
        if page.title == nil, let header = json.at("header", "musicDetailHeaderRenderer") {
            applyDetailHeader(header, to: &page)
        }

        // Canonical URL is `…/playlist?list=OLAK5uy_…`
        if page.playlistId == nil, let url = json.at("microformat", "microformatDataRenderer", "urlCanonical")?.string {
            page.playlistId = URLComponents(string: url)?.queryItems?.first { $0.name == "list" }?.value
        }

        page.songs = songs(in: json, firstTabSection: firstTabSection, header: page)
        if page.songCount == 0 { page.songCount = page.songs.count }
        return page
    }

    private static func applyResponsiveHeader(_ header: JSONNode, to page: inout YouTubeMusicAlbumPage) {
        page.title = header["title"]?.text
        page.artists = ArtistCredits.parse(runs: header.at("straplineTextOne", "runs").elements)
        if page.artists.isEmpty {
            page.artists = ArtistCredits.parse(runs: header.at("subtitle", "runs").elements)
        }
        applySecondSubtitle(header, to: &page)
        page.thumbnailUrl = header.thumbnailURL
    }

    private static func applyDetailHeader(_ header: JSONNode, to page: inout YouTubeMusicAlbumPage) {
        page.title = header["title"]?.text
        page.artists += ArtistCredits.parse(runs: header.at("subtitle", "runs").elements)
        applySecondSubtitle(header, to: &page)
        page.thumbnailUrl = page.thumbnailUrl ?? header.thumbnailURL

        // The play menu item carries the album's playlist
        for item in header.at("menu", "menuRenderer", "items").elements {
            let endpoint = item.at("menuNavigationItemRenderer", "navigationEndpoint", "watchEndpoint")
            page.playlistId = endpoint?["playlistId"]?.string ?? page.playlistId
        }
    }

    /// Year, track count and clock length from "2024 • 12 songs • 45:30"
    private static func applySecondSubtitle(_ header: JSONNode, to page: inout YouTubeMusicAlbumPage) {
        for run in header.at("secondSubtitle", "runs").elements {
            guard let text = run["text"]?.string?.trimmingCharacters(in: .whitespaces) else { continue }
            if let year = YouTubeMusicItemParser.bareYear(text) {
                page.year = year
            } else if ["song", "Song", "track", "Track"].contains(where: { text.contains($0) }) {
                if let count = firstNumber(in: text) { page.songCount = count }
            } else if text.contains(":") {
                page.duration = DurationFormat.parseClock(text) ?? 0
            }
        }
    }

    /// Tracks of a two-column page's secondary column (else its first tab section), or of every single-column section
    private static func songs(in page: JSONNode, firstTabSection: JSONNode?, header: YouTubeMusicAlbumPage) -> [YouTubeMusicSong] {
        guard page.at("contents", "twoColumnBrowseResultsRenderer") != nil else {
            return (BrowseLens.browseSections(page) ?? []).flatMap { shelfSongs($0, header: header) }
        }
        let songs = BrowseLens.secondarySections(page).flatMap { shelfSongs($0, header: header) }
        return songs.isEmpty ? firstTabSection.map { shelfSongs($0, header: header) } ?? [] : songs
    }

    /// Track rows leave out the artwork, artists and album the header shows, so they take the album's
    private static func shelfSongs(_ section: JSONNode, header: YouTubeMusicAlbumPage) -> [YouTubeMusicSong] {
        // An item section wraps its shelves one level deeper
        if let inner = section.at("itemSectionRenderer", "contents") {
            return inner.elements.flatMap { shelfSongs($0, header: header) }
        }
        let rows = section.at("musicPlaylistShelfRenderer", "contents").map { Array($0.elements) }
            ?? section["musicShelfRenderer"].map(YouTubeMusicShelfParser.shelfItems) ?? []
        return YouTubeMusicPlaylistParser.songs(inRows: rows).map { song in
            var song = song
            song.thumbnailUrl = song.thumbnailUrl ?? header.thumbnailUrl
            if song.artists.isEmpty { song.artists = header.artists }
            song.album = song.album ?? header.title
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
