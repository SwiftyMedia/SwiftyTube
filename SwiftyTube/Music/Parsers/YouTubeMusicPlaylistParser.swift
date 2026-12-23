//
//  YouTubeMusicPlaylistParser.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation

/// Parses a playlist browse response (`VL…`)
public enum YouTubeMusicPlaylistParser: Sendable {
    /// Header from the first page, with the songs of every page. `PlaylistDetailService.playlistPage` fetches and reads them all
    public static func page(firstPage: JSONNode, songs: [YouTubeMusicSong] = []) -> YouTubeMusicPlaylistPage {
        // YouTube Music sends the editable header only for the account's own playlists
        var page = YouTubeMusicPlaylistPage(isEditable: firstPage.contains("musicEditablePlaylistDetailHeaderRenderer"))
        if let header = header(in: firstPage) {
            applyHeader(header, to: &page)
        }

        page.songs = songs
        // Summed track lengths beat the rounded header length, but only when every track is there
        let headerCount = page.songCount
        if page.songCount == 0 { page.songCount = page.songs.count }
        if page.songs.count >= headerCount, let songDuration = totalDuration(of: page.songs), songDuration > 0 {
            page.duration = songDuration
        }
        return page
    }

    /// Sum of track lengths; nil when a track has no length (0) or a bad one, or the sum overflows
    private static func totalDuration(of songs: [YouTubeMusicSong]) -> Int? {
        var total = 0
        for song in songs {
            guard song.duration > 0 else { return nil }
            let (sum, overflow) = total.addingReportingOverflow(song.duration)
            if overflow { return nil }
            total = sum
        }
        return total
    }

    /// Track count the page's header states ("100 songs"), nil when it states none
    static func headerSongCount(in page: JSONNode) -> Int? {
        guard let header = header(in: page) else { return nil }
        var page = YouTubeMusicPlaylistPage()
        applySecondSubtitle(header, to: &page)
        return page.songCount > 0 ? page.songCount : nil
    }

    /// Songs of playlist track rows, rows without a video id dropped
    public static func songs(inRows rows: some Sequence<JSONNode>) -> [YouTubeMusicSong] {
        rows.compactMap { $0["musicResponsiveListItemRenderer"].flatMap(YouTubeMusicItemParser.song) }
    }

    /// The responsive header, the editable header's inner header, else the top-level header
    private static func header(in page: JSONNode) -> JSONNode? {
        let firstItem = BrowseLens.firstSectionItem(page)
        let section = (firstItem?.at("itemSectionRenderer", "contents")).elements.first ?? firstItem
        func detailOrResponsive(_ header: JSONNode?) -> JSONNode? {
            header?["musicDetailHeaderRenderer"] ?? header?["musicResponsiveHeaderRenderer"]
        }
        return section?["musicResponsiveHeaderRenderer"]
            ?? detailOrResponsive(section?.at("musicEditablePlaylistDetailHeaderRenderer", "header"))
            ?? detailOrResponsive(page["header"])
    }

    private static func applyHeader(_ header: JSONNode, to page: inout YouTubeMusicPlaylistPage) {
        page.title = header["title"]?.text
        page.thumbnailUrl = header.thumbnailURL
        page.descriptionText = header["description"]?.text

        if let strapline = header.at("straplineTextOne", "runs").elements.first, let name = strapline["text"]?.string {
            page.authorName = name
            page.authorBrowseId = strapline.browseId
        }
        if page.authorName == nil, let stack = header.at("facepile", "avatarStackViewModel") {
            applyFacepile(stack, to: &page)
        }
        if page.authorName == nil {
            applySubtitleAuthor(header, to: &page)
        }
        applySecondSubtitle(header, to: &page)
    }

    /// Owner of self-authored playlists, shown as an avatar stack
    private static func applyFacepile(_ stack: JSONNode, to page: inout YouTubeMusicPlaylistPage) {
        page.authorName = stack.at("text", "content")?.string
        page.authorBrowseId = stack.at(
            "rendererContext", "commandContext", "onTap", "innertubeCommand", "browseEndpoint", "browseId"
        )?.string
        page.authorAvatarUrl = stack["avatars"].elements.first?.at("avatarViewModel", "image", "sources")
            .elements.first?["url"]?.string
        if page.authorAvatarUrl == nil {
            SwiftyTubeLog.debug("Playlist facepile without an avatar URL, keys=\(stack.members.map(\.key).sorted())")
        }
    }

    /// First plain subtitle run, replaced by the first linked one
    private static func applySubtitleAuthor(_ header: JSONNode, to page: inout YouTubeMusicPlaylistPage) {
        for run in header.at("subtitle", "runs").elements {
            let text = run["text"]?.string?.trimmingCharacters(in: .whitespaces) ?? ""
            if text.isEmpty || text == "•" { continue }
            if let browseId = run.browseId {
                page.authorName = text
                page.authorBrowseId = browseId
                break
            }
            page.authorName = page.authorName ?? text
        }
    }

    /// Track count and length from "120 songs • 6+ hours" or "12 songs • 45:30"
    private static func applySecondSubtitle(_ header: JSONNode, to page: inout YouTubeMusicPlaylistPage) {
        for run in header.at("secondSubtitle", "runs").elements {
            guard let text = run["text"]?.string?.trimmingCharacters(in: .whitespaces) else { continue }
            if ["song", "Song", "track", "Track", "video", "Video"].contains(where: { text.contains($0) }) {
                if let count = YouTubeMusicAlbumParser.firstNumber(in: text) { page.songCount = count }
            } else if text.contains(":") {
                page.duration = DurationFormat.parseClock(text) ?? 0
            } else if let length = spokenLength(text.lowercased()) {
                page.duration = length
            }
        }
    }

    /// Every unit of "1 hr 23 mins", "6+ hours" or "1,200 minutes"; nil when there is none or it overflows
    static func spokenLength(_ text: String) -> Int? {
        // "6+ hours" counts as 6 hours, and digit grouping is dropped
        let plain = text.replacingOccurrences(of: "+", with: " ")
            .replacingOccurrences(of: #"(?<=\d)[,.\x{00A0}\x{202F}'’ ](?=\d)"#, with: "", options: .regularExpression)
        return DurationFormat.parseSpoken(plain)
    }
}
