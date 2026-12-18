//
//  YouTubeMusicPlaylistParser.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation

/// Parses a playlist browse response (`VL…`) plus the track rows of all its pages
public enum YouTubeMusicPlaylistParser: Sendable {
    /// Header from the first page, tracks from `rows` (every page's rows, as `PlaylistDetailService.fetchPlaylistRows` returns them)
    public static func page(firstPage json: [String: Any], rows: [[String: Any]]) -> YouTubeMusicPlaylistPage {
        var page = YouTubeMusicPlaylistPage(isEditable: containsEditableHeader(in: json))
        if let header = header(in: json) {
            applyHeader(header, to: &page)
        }

        page.songs = songs(inRows: rows)
        if page.songCount == 0 { page.songCount = page.songs.count }
        // Summed track lengths beat the rounded header length
        if let songDuration = totalDuration(of: page.songs), songDuration > 0 { page.duration = songDuration }
        return page
    }

    /// Sum of track lengths; nil when a length is negative or the sum overflows
    private static func totalDuration(of songs: [YouTubeMusicSong]) -> Int? {
        var total = 0
        for song in songs {
            guard song.duration >= 0 else { return nil }
            let (sum, overflow) = total.addingReportingOverflow(song.duration)
            if overflow { return nil }
            total = sum
        }
        return total
    }

    /// Songs of playlist track rows, rows without a video id dropped
    public static func songs(inRows rows: [[String: Any]]) -> [YouTubeMusicSong] {
        rows.compactMap { row in
            (row["musicResponsiveListItemRenderer"] as? [String: Any]).flatMap(YouTubeMusicItemParser.song)
        }
    }

    /// True when `musicEditablePlaylistDetailHeaderRenderer` appears anywhere; YouTube Music sends it only for the account's own playlists
    static func containsEditableHeader(in value: Any) -> Bool {
        var stack: [Any] = [value]
        while let node = stack.popLast() {
            if let dict = node as? [String: Any] {
                if dict["musicEditablePlaylistDetailHeaderRenderer"] != nil { return true }
                stack.append(contentsOf: dict.values)
            } else if let array = node as? [Any] {
                stack.append(contentsOf: array)
            }
        }
        return false
    }

    /// The responsive header, the editable header's inner header, else the top-level header
    private static func header(in json: [String: Any]) -> [String: Any]? {
        let firstItem = BrowseLens.firstSectionItem(json)
        let section = firstItem
            .flatMap { InnerTubeDecode.array(at: ["itemSectionRenderer", "contents"], in: $0)?.first }
            ?? firstItem
        func detailOrResponsive(_ dict: [String: Any]?) -> [String: Any]? {
            dict?["musicDetailHeaderRenderer"] as? [String: Any] ?? dict?["musicResponsiveHeaderRenderer"] as? [String: Any]
        }
        return section?["musicResponsiveHeaderRenderer"] as? [String: Any]
            ?? detailOrResponsive(InnerTubeDecode.dict(at: ["musicEditablePlaylistDetailHeaderRenderer", "header"], in: section ?? [:]))
            ?? detailOrResponsive(json["header"] as? [String: Any])
    }

    private static func applyHeader(_ header: [String: Any], to page: inout YouTubeMusicPlaylistPage) {
        page.title = InnerTubeJSON.runsText(header["title"] as? [String: Any])
        page.thumbnailUrl = InnerTubeJSON.musicThumbnailURL(header)
        page.descriptionText = InnerTubeJSON.runsText(header["description"] as? [String: Any])

        if let firstRun = InnerTubeDecode.array(at: ["straplineTextOne", "runs"], in: header)?.first,
           let text = firstRun["text"] as? String {
            page.authorName = text
            page.authorBrowseId = InnerTubeDecode.string(at: ["navigationEndpoint", "browseEndpoint", "browseId"], in: firstRun)
        }
        if page.authorName == nil,
           let stack = InnerTubeDecode.dict(at: ["facepile", "avatarStackViewModel"], in: header) {
            applyFacepile(stack, to: &page)
        }
        if page.authorName == nil {
            applySubtitleAuthor(header, to: &page)
        }
        applySecondSubtitle(header, to: &page)
    }

    /// Owner of self-authored playlists, shown as an avatar stack
    private static func applyFacepile(_ stack: [String: Any], to page: inout YouTubeMusicPlaylistPage) {
        page.authorName = InnerTubeDecode.string(at: ["text", "content"], in: stack)
        page.authorBrowseId = InnerTubeDecode.string(
            at: ["rendererContext", "commandContext", "onTap", "innertubeCommand", "browseEndpoint", "browseId"],
            in: stack
        )
        let firstAvatar = (stack["avatars"] as? [[String: Any]])?.first
        let firstSource = firstAvatar.flatMap { InnerTubeDecode.array(at: ["avatarViewModel", "image", "sources"], in: $0)?.first }
        page.authorAvatarUrl = firstSource?["url"] as? String
        if page.authorAvatarUrl == nil {
            SwiftyTubeLog.debug("Playlist facepile without an avatar URL, keys=\(stack.keys.sorted())")
        }
    }

    /// First plain subtitle run, replaced by the first linked one
    private static func applySubtitleAuthor(_ header: [String: Any], to page: inout YouTubeMusicPlaylistPage) {
        for run in InnerTubeDecode.array(at: ["subtitle", "runs"], in: header) ?? [] {
            guard let text = run["text"] as? String else { continue }
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed == "•" { continue }
            if let browseId = InnerTubeDecode.string(at: ["navigationEndpoint", "browseEndpoint", "browseId"], in: run) {
                page.authorName = trimmed
                page.authorBrowseId = browseId
                break
            } else if page.authorName == nil {
                page.authorName = trimmed
            }
        }
    }

    /// Track count and length from "120 songs • 6+ hours" or "12 songs • 45:30"
    private static func applySecondSubtitle(_ header: [String: Any], to page: inout YouTubeMusicPlaylistPage) {
        for run in InnerTubeDecode.array(at: ["secondSubtitle", "runs"], in: header) ?? [] {
            guard let text = run["text"] as? String else { continue }
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            let lower = trimmed.lowercased()
            if ["song", "Song", "track", "Track", "video", "Video"].contains(where: { trimmed.contains($0) }) {
                if let count = YouTubeMusicAlbumParser.firstNumber(in: trimmed) { page.songCount = count }
            } else if trimmed.contains(":") {
                page.duration = DurationFormat.parseClock(trimmed) ?? 0
            } else if ["min", "mins", "minute", "minutes"].contains(where: { lower.hasSuffix($0) }) {
                if let length = seconds(YouTubeMusicAlbumParser.firstNumber(in: trimmed), per: 60) { page.duration = length }
            } else if ["hour", "hours", "hr", "hrs"].contains(where: { lower.hasSuffix($0) }) {
                if let length = seconds(YouTubeMusicAlbumParser.firstNumber(in: trimmed), per: 3600) { page.duration = length }
            }
        }
    }

    /// `count` units in seconds; nil when the product overflows
    private static func seconds(_ count: Int?, per unit: Int) -> Int? {
        guard let count else { return nil }
        let (product, overflow) = count.multipliedReportingOverflow(by: unit)
        return overflow ? nil : product
    }
}
