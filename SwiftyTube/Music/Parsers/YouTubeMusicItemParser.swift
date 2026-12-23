//
//  YouTubeMusicItemParser.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation

/// Parses YouTube Music cards (`musicTwoRowItemRenderer`) and list rows (`musicResponsiveListItemRenderer`) into typed items
public enum YouTubeMusicItemParser: Sendable {
    /// Cards and song rows of a shelf's `contents`, unknown shapes dropped
    public static func items(in contents: some Sequence<JSONNode>) -> [YouTubeMusicItem] {
        contents.compactMap { item in
            if let card = item["musicTwoRowItemRenderer"] { return twoRowItem(card) }
            return item["musicResponsiveListItemRenderer"].flatMap(song).map(YouTubeMusicItem.song)
        }
    }

    /// A two-row card, typed by its browse page type; watch-only cards are songs
    public static func twoRowItem(_ card: JSONNode) -> YouTubeMusicItem? {
        switch pageType(of: card) {
        case nil: hasWatchEndpoint(card) ? song(card).map(YouTubeMusicItem.song) : nil
        case "MUSIC_PAGE_TYPE_ALBUM", "MUSIC_PAGE_TYPE_AUDIOBOOK": album(card).map(YouTubeMusicItem.album)
        case "MUSIC_PAGE_TYPE_ARTIST": artist(card).map(YouTubeMusicItem.artist)
        case "MUSIC_PAGE_TYPE_PLAYLIST": playlist(card).map(YouTubeMusicItem.playlist)
        case "MUSIC_PAGE_TYPE_PODCAST_SHOW_DETAIL_PAGE": podcast(card).map(YouTubeMusicItem.podcast)
        case "MUSIC_PAGE_TYPE_NON_MUSIC_AUDIO_TRACK_PAGE": episode(card).map(YouTubeMusicItem.episode)
        default: nil
        }
    }

    /// A song from a list row or a two-row card; nil without a video id
    public static func song(_ row: JSONNode) -> YouTubeMusicSong? {
        guard let videoId = videoId(of: row) else { return nil }
        var song = row["flexColumns"] != nil ? listSong(row, videoId: videoId) : twoRowSong(row, videoId: videoId)
        song.duration = DurationFormat.parseRendererDuration(row)
        song.playlistId = watchPlaylistId(of: row)
        // Its place varies by row shape
        song.setVideoId = row.firstString("playlistSetVideoId").flatMap { $0.isEmpty ? nil : $0 }
        return song
    }

    /// An album card, credits and year from its subtitle; nil without a browse id
    public static func album(_ card: JSONNode) -> YouTubeMusicAlbum? {
        guard let browseId = card.browseId else { return nil }
        var runs = Array(card.at("subtitle", "runs").elements)
        // Drop a leading release type ("Single", "EP"), which credits no one
        if let label = runs.first?["text"]?.string?.trimmingCharacters(in: .whitespaces).lowercased(),
           releaseTypeLabels.contains(label) {
            runs.removeFirst()
        }
        return YouTubeMusicAlbum(
            browseId: browseId,
            title: card["title"]?.text ?? "Unknown",
            artists: ArtistCredits.parse(runs: runs),
            year: runs.lazy.compactMap { ($0["text"]?.string).flatMap(bareYear) }.first,
            thumbnailUrl: thumbnail(of: card),
            playlistId: watchPlaylistId(of: card),
            isExplicit: isExplicit(card)
        )
    }

    /// An artist card; nil without a browse id
    public static func artist(_ card: JSONNode) -> YouTubeMusicArtist? {
        card.browseId.map {
            YouTubeMusicArtist(browseId: $0, name: card["title"]?.text ?? "Unknown", thumbnailUrl: thumbnail(of: card))
        }
    }

    /// A playlist card; nil without a browse id
    public static func playlist(_ card: JSONNode) -> YouTubeMusicPlaylist? {
        card.browseId.map {
            YouTubeMusicPlaylist(
                browseId: $0,
                title: card["title"]?.text ?? "Unknown",
                author: runTexts(card["subtitle"]).first,
                thumbnailUrl: thumbnail(of: card)
            )
        }
    }

    /// A podcast show card; nil without a browse id
    public static func podcast(_ card: JSONNode) -> YouTubeMusicPodcast? {
        card.browseId.map {
            YouTubeMusicPodcast(browseId: $0, title: card["title"]?.text ?? "Unknown", thumbnailUrl: thumbnail(of: card))
        }
    }

    /// An episode card or list row; nil without a video id
    public static func episode(_ row: JSONNode) -> YouTubeMusicEpisode? {
        guard let videoId = videoId(of: row) else { return nil }
        var duration = DurationFormat.parseRendererDuration(row)
        if duration == 0 { duration = progressDuration(row) }
        // The byline carries "views • date" alongside the duration
        var publishDate: String?
        var viewsText: String?
        for run in (row.flexColumn(1)?["runs"]).elements {
            let text = run["text"]?.string?.trimmingCharacters(in: .whitespaces) ?? ""
            if text.isEmpty || text == "•" || text.contains(":") { continue }
            let lower = text.lowercased()
            // A spoken length ("1 hr") is never the date; a relative date ("2 hours ago") is
            if !lower.contains("ago"), let spoken = DurationFormat.parseSpoken(text) {
                if duration == 0 { duration = spoken }
            } else if lower.contains("view") || lower.contains("listening") || lower.contains("download") {
                viewsText = viewsText ?? text
            } else {
                publishDate = publishDate ?? text
            }
        }
        return YouTubeMusicEpisode(
            videoId: videoId,
            title: row["title"]?.text ?? row.flexColumn(0)?.text ?? "Unknown",
            duration: duration,
            thumbnailUrl: thumbnail(of: row),
            publishDate: publishDate,
            descriptionText: row["description"]?.text,
            viewsText: viewsText
        )
    }

    /// An episode's length from its progress bar, or 0
    static func progressDuration(_ row: JSONNode) -> Int {
        guard let text = row.at("playbackProgress", "musicPlaybackProgressRenderer", "durationText")?.text else { return 0 }
        return DurationFormat.parseClock(text) ?? DurationFormat.parseSpoken(text) ?? 0
    }

    /// Browse page type of a row's own navigation endpoint
    public static func pageType(of row: JSONNode) -> String? {
        row.at(
            "navigationEndpoint", "browseEndpoint", "browseEndpointContextSupportedConfigs", "browseEndpointContextMusicConfig", "pageType"
        )?.string
    }

    /// True when the row's own navigation endpoint is a watch endpoint
    public static func hasWatchEndpoint(_ row: JSONNode) -> Bool {
        row.at("navigationEndpoint", "watchEndpoint") != nil
    }

    /// True when `badges` (list rows) or `subtitleBadges` (cards) hold the explicit badge
    public static func isExplicit(_ row: JSONNode) -> Bool {
        [row["badges"], row["subtitleBadges"]].contains { badges in
            badges.elements.contains {
                $0.at("musicInlineBadgeRenderer", "icon", "iconType")?.string == "MUSIC_EXPLICIT_BADGE"
            }
        }
    }
}

// MARK: - Songs

extension YouTubeMusicItemParser {
    /// Song from a list row: artists and album from the byline and album columns
    private static func listSong(_ row: JSONNode, videoId: String) -> YouTubeMusicSong {
        let runs = Array((row.flexColumn(1)?["runs"]).elements)
        var album: String?
        var albumId: String?

        // A dedicated album column links the album page
        if let link = (row.flexColumn(2)?["runs"]).elements.first, let name = link["text"]?.string, let browseId = link.browseId {
            album = name
            albumId = browseId
        }

        // "Song • A & B • Album • 3:21": the first group that credits anyone is the artists
        let groups = dotGroups(runs)
        var artists: [ArtistCredit] = []
        let creditGroup = groups.firstIndex {
            artists = ArtistCredits.parse(runs: $0)
            return !artists.isEmpty
        }
        if album == nil {
            if let link = runs.first(where: { albumLink(in: $0) != nil }) {
                album = link["text"]?.string?.trimmingCharacters(in: .whitespaces)
                albumId = albumLink(in: link)
            } else if let creditGroup, groups.indices.contains(creditGroup + 1) {
                album = plainAlbumName(groups[creditGroup + 1])
            }
        }
        let stats = itemStats(from: creditSegments(runs))
        return YouTubeMusicSong(
            videoId: videoId,
            title: row.flexColumn(0)?.text ?? "Unknown",
            artists: artists,
            album: album,
            albumId: albumId,
            thumbnailUrl: thumbnail(of: row),
            isExplicit: isExplicit(row),
            viewCount: stats.viewCount,
            year: stats.year,
            isVideo: stats.startsWithVideo,
            musicVideoType: VideoAvailability.rowMusicVideoType(row)
        )
    }

    /// Song from a two-row card: artists and album from the subtitle runs
    private static func twoRowSong(_ card: JSONNode, videoId: String) -> YouTubeMusicSong {
        let runs = Array(card.at("subtitle", "runs").elements)
        let album = runs.last { trimmedText($0) != nil && $0.browseId?.hasPrefix("MPREb_") == true }
        let stats = itemStats(from: dotGroups(runs).map { $0.compactMap(trimmedText) })
        return YouTubeMusicSong(
            videoId: videoId,
            title: card["title"]?.text ?? "Unknown",
            artists: ArtistCredits.parse(runs: runs),
            album: album.flatMap(trimmedText),
            albumId: album?.browseId,
            thumbnailUrl: thumbnail(of: card),
            isExplicit: isExplicit(card),
            viewCount: stats.viewCount,
            year: stats.year,
            isVideo: stats.startsWithVideo,
            musicVideoType: VideoAvailability.rowMusicVideoType(card)
        )
    }

    /// Subtitle stats of a song row
    private struct ItemStats {
        var viewCount: Int64?
        var year: Int?
        var startsWithVideo = false
    }

    /// View count, year and "Video" lead scraped from subtitle segments
    private static func itemStats(from segments: [[String]]) -> ItemStats {
        var stats = ItemStats()
        for text in segments.joined() {
            if stats.viewCount == nil, let count = CountFormat.parseCompactCount(text) { stats.viewCount = count }
            if stats.year == nil, let year = bareYear(text) { stats.year = year }
        }
        stats.startsWithVideo = segments.first?.first?
            .trimmingCharacters(in: .whitespaces).lowercased() == "video"
        return stats
    }

    /// Subtitle labels that type an album card rather than credit anyone
    private static let releaseTypeLabels: Set<String> = ["album", "single", "ep", "audiobook"]

    /// A bare four-digit release year
    static func bareYear(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.count == 4, let year = Int(trimmed), year > 1900, year < 2100 else { return nil }
        return year
    }
}

// MARK: - Row fields

extension YouTubeMusicItemParser {
    /// Video id from the row itself, its playlist data, title run, play button or navigation endpoint
    static func videoId(of row: JSONNode) -> String? {
        row["videoId"]?.string
            ?? row.at("playlistItemData", "videoId")?.string
            ?? (row.flexColumn(0)?["runs"]).elements.first?.at("navigationEndpoint", "watchEndpoint", "videoId")?.string
            ?? playButtonVideoId(of: row)
            ?? row.at("navigationEndpoint", "watchEndpoint", "videoId")?.string
    }

    static func playButtonVideoId(of row: JSONNode) -> String? {
        row.at(
            "overlay", "musicItemThumbnailOverlayRenderer", "content", "musicPlayButtonRenderer",
            "playNavigationEndpoint", "watchEndpoint", "videoId"
        )?.string
    }

    /// Playlist id of the row's own watch endpoint
    static func watchPlaylistId(of row: JSONNode) -> String? {
        row.at("navigationEndpoint", "watchEndpoint", "playlistId")?.string
    }

    /// The largest artwork of a list row or a card
    static func thumbnail(of row: JSONNode) -> String? {
        row.at("thumbnailRenderer", "musicThumbnailRenderer")?.thumbnailURL ?? row.thumbnailURL
    }

    /// Run texts that aren't blank or a separator
    static func runTexts(_ text: JSONNode?) -> [String] {
        (text?["runs"]).elements.compactMap { $0["text"]?.string }
            .filter { $0 != " • " && !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    private static func trimmedText(_ run: JSONNode) -> String? {
        let text = run["text"]?.string?.trimmingCharacters(in: .whitespaces) ?? ""
        return text.isEmpty || text == "•" || text == "·" ? nil : text
    }

    /// Runs between "•" separators, blank runs dropped
    static func dotGroups(_ runs: [JSONNode]) -> [[JSONNode]] {
        var groups: [[JSONNode]] = [[]]
        for run in runs {
            let text = run["text"]?.string?.trimmingCharacters(in: .whitespaces) ?? ""
            if text == "•" || text == "·" {
                groups.append([])
            } else if !text.isEmpty {
                groups[groups.count - 1].append(run)
            }
        }
        return groups.filter { !$0.isEmpty }
    }

    /// The album browse id a run links to, if it links an album
    private static func albumLink(in run: JSONNode) -> String? {
        run.browseId.flatMap { $0.hasPrefix("MPREb_") || pageType(of: run) == "MUSIC_PAGE_TYPE_ALBUM" ? $0 : nil }
    }

    /// An unlinked album name: one plain run that isn't a count, year or length
    private static func plainAlbumName(_ group: [JSONNode]) -> String? {
        guard group.count == 1, group[0]["navigationEndpoint"] == nil, let text = trimmedText(group[0]),
              ArtistCredits.isArtistName(text), DurationFormat.parseSpoken(text) == nil else { return nil }
        return text
    }

    /// Trimmed run texts grouped between credit separators
    private static func creditSegments(_ runs: [JSONNode]) -> [[String]] {
        let separators: Set<String> = ["•", "·", ",", "&", "and", "feat.", "ft.", "featuring"]
        let texts = runs.compactMap { $0["text"]?.string?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return texts.split { separators.contains($0.lowercased()) }.map(Array.init)
    }
}
