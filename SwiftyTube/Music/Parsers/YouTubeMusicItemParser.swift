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
    public static func items(in contents: [[String: Any]]) -> [YouTubeMusicItem] {
        contents.compactMap { itemDict in
            if let twoRow = itemDict["musicTwoRowItemRenderer"] as? [String: Any] {
                return twoRowItem(twoRow)
            }
            if let responsiveList = itemDict["musicResponsiveListItemRenderer"] as? [String: Any] {
                return song(responsiveList).map(YouTubeMusicItem.song)
            }
            return nil
        }
    }

    /// A two-row card, typed by its browse page type; watch-only cards are songs
    public static func twoRowItem(_ renderer: [String: Any]) -> YouTubeMusicItem? {
        let pageType = pageType(of: renderer)
        if hasWatchEndpoint(renderer) && pageType == nil {
            return song(renderer).map(YouTubeMusicItem.song)
        }
        switch pageType {
        case "MUSIC_PAGE_TYPE_ALBUM", "MUSIC_PAGE_TYPE_AUDIOBOOK":
            return album(renderer).map(YouTubeMusicItem.album)
        case "MUSIC_PAGE_TYPE_ARTIST":
            return artist(renderer).map(YouTubeMusicItem.artist)
        case "MUSIC_PAGE_TYPE_PLAYLIST":
            return playlist(renderer).map(YouTubeMusicItem.playlist)
        case "MUSIC_PAGE_TYPE_PODCAST_SHOW_DETAIL_PAGE":
            return podcast(renderer).map(YouTubeMusicItem.podcast)
        case "MUSIC_PAGE_TYPE_NON_MUSIC_AUDIO_TRACK_PAGE":
            return episode(renderer).map(YouTubeMusicItem.episode)
        default:
            return nil
        }
    }

    /// A song from a list row or a two-row card; nil without a video id
    public static func song(_ renderer: [String: Any]) -> YouTubeMusicSong? {
        guard let videoId = videoId(of: renderer) else { return nil }
        let duration = DurationFormat.parseRendererDuration(renderer)
        let playlistId = watchPlaylistId(of: renderer)
        var song: YouTubeMusicSong
        if let flexColumns = renderer["flexColumns"] as? [[String: Any]] {
            song = listSong(renderer, flexColumns: flexColumns, videoId: videoId)
        } else {
            song = twoRowSong(renderer, videoId: videoId)
        }
        song.duration = duration
        song.playlistId = playlistId
        song.setVideoId = setVideoId(in: renderer)
        return song
    }

    /// An album card, credits and year from its subtitle; nil without a browse id
    public static func album(_ renderer: [String: Any]) -> YouTubeMusicAlbum? {
        guard let browseId = browseId(of: renderer) else { return nil }
        var runs = InnerTubeDecode.array(at: ["subtitle", "runs"], in: renderer) ?? []
        // Drop a leading release type ("Single", "EP"), which credits no one
        if let label = (runs.first?["text"] as? String)?.trimmingCharacters(in: .whitespaces).lowercased(),
           releaseTypeLabels.contains(label) {
            runs.removeFirst()
        }
        return YouTubeMusicAlbum(
            browseId: browseId,
            title: InnerTubeJSON.runsText(renderer["title"] as? [String: Any]) ?? "Unknown",
            artists: ArtistCredits.parse(runs: runs),
            year: runs.lazy.compactMap { ($0["text"] as? String).flatMap(bareYear) }.first,
            thumbnailUrl: twoRowThumbnail(renderer),
            playlistId: watchPlaylistId(of: renderer),
            isExplicit: isExplicit(renderer)
        )
    }

    /// An artist card; nil without a browse id
    public static func artist(_ renderer: [String: Any]) -> YouTubeMusicArtist? {
        guard let browseId = browseId(of: renderer) else { return nil }
        return YouTubeMusicArtist(
            browseId: browseId,
            name: InnerTubeJSON.runsText(renderer["title"] as? [String: Any]) ?? "Unknown",
            thumbnailUrl: twoRowThumbnail(renderer)
        )
    }

    /// A playlist card; nil without a browse id
    public static func playlist(_ renderer: [String: Any]) -> YouTubeMusicPlaylist? {
        guard let browseId = browseId(of: renderer) else { return nil }
        return YouTubeMusicPlaylist(
            browseId: browseId,
            title: InnerTubeJSON.runsText(renderer["title"] as? [String: Any]) ?? "Unknown",
            author: InnerTubeJSON.runsTexts(renderer["subtitle"] as? [String: Any]).first,
            thumbnailUrl: twoRowThumbnail(renderer)
        )
    }

    /// A podcast show card; nil without a browse id
    public static func podcast(_ renderer: [String: Any]) -> YouTubeMusicPodcast? {
        guard let browseId = browseId(of: renderer) else { return nil }
        return YouTubeMusicPodcast(
            browseId: browseId,
            title: InnerTubeJSON.runsText(renderer["title"] as? [String: Any]) ?? "Unknown",
            thumbnailUrl: twoRowThumbnail(renderer)
        )
    }

    /// An episode card or list row; nil without a video id
    public static func episode(_ renderer: [String: Any]) -> YouTubeMusicEpisode? {
        guard let videoId = videoId(of: renderer) else { return nil }
        var duration = DurationFormat.parseRendererDuration(renderer)
        if duration == 0,
           let progress = renderer["playbackProgress"] as? [String: Any],
           let progressRenderer = progress["musicPlaybackProgressRenderer"] as? [String: Any],
           let durationText = InnerTubeJSON.runsText(progressRenderer["durationText"] as? [String: Any]),
           !durationText.isEmpty {
            duration = DurationFormat.parseClock(durationText)
                ?? DurationFormat.parseSpoken(durationText)
                ?? 0
        }
        // Subtitle runs carry "views • date" alongside the duration
        var publishDate: String?
        var viewsText: String?
        if let flexColumns = renderer["flexColumns"] as? [[String: Any]] {
            for run in flexTextRuns(flexColumns, index: 1) {
                guard let text = run["text"] as? String else { continue }
                let trimmed = text.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty || trimmed == "•" || trimmed.contains(":") { continue }
                let lower = trimmed.lowercased()
                // A spoken length ("1 hr") is never the date; a relative date ("2 hours ago") is
                if !lower.contains("ago"), let spoken = DurationFormat.parseSpoken(trimmed) {
                    if duration == 0 { duration = spoken }
                    continue
                }
                if lower.contains("view") || lower.contains("listening") || lower.contains("download") {
                    viewsText = viewsText ?? trimmed
                } else if publishDate == nil {
                    publishDate = trimmed
                }
            }
        }
        // List rows carry the title in the first flex column and art in `musicThumbnailRenderer`
        let flexTitle = (renderer["flexColumns"] as? [[String: Any]]).flatMap { flexText($0, index: 0) }
        return YouTubeMusicEpisode(
            videoId: videoId,
            title: InnerTubeJSON.runsText(renderer["title"] as? [String: Any]) ?? flexTitle ?? "Unknown",
            duration: duration,
            thumbnailUrl: twoRowThumbnail(renderer) ?? responsiveThumbnail(renderer),
            publishDate: publishDate,
            descriptionText: InnerTubeJSON.runsText(renderer["description"] as? [String: Any]),
            viewsText: viewsText
        )
    }

    /// Browse page type of a renderer's own navigation endpoint
    public static func pageType(of renderer: [String: Any]) -> String? {
        InnerTubeDecode.string(
            at: [
                "navigationEndpoint", "browseEndpoint", "browseEndpointContextSupportedConfigs",
                "browseEndpointContextMusicConfig", "pageType"
            ],
            in: renderer
        )
    }

    /// True when the renderer's own navigation endpoint is a watch endpoint
    public static func hasWatchEndpoint(_ renderer: [String: Any]) -> Bool {
        (renderer["navigationEndpoint"] as? [String: Any])?["watchEndpoint"] != nil
    }

    /// True when `badges` (list rows) or `subtitleBadges` (cards) hold the explicit badge
    public static func isExplicit(_ renderer: [String: Any]) -> Bool {
        ["badges", "subtitleBadges"].contains { key in
            (renderer[key] as? [[String: Any]])?.contains(where: isExplicitBadge) == true
        }
    }
}

// MARK: - Songs

extension YouTubeMusicItemParser {
    /// Song from a list row: artists and album from the subtitle and album columns
    private static func listSong(_ renderer: [String: Any], flexColumns: [[String: Any]], videoId: String) -> YouTubeMusicSong {
        let runs = flexTextRuns(flexColumns, index: 1)
        let segments = splitRunsBySeparator(runs)
        var album: String?
        var albumId: String?

        // A dedicated album column links the album page
        if flexColumns.indices.contains(2),
           let firstRun = flexTextRuns(flexColumns, index: 2).first,
           let name = firstRun["text"] as? String,
           let browseId = InnerTubeDecode.string(at: ["navigationEndpoint", "browseEndpoint", "browseId"], in: firstRun) {
            album = name
            albumId = browseId
        }

        // "Song • A & B • Album • 3:21": the first group that credits anyone is the artists
        let groups = dotGroups(runs)
        let creditGroup = groups.firstIndex { !ArtistCredits.parse(runs: $0).isEmpty }
        let artists = creditGroup.map { ArtistCredits.parse(runs: groups[$0]) } ?? []
        if album == nil {
            if let link = runs.first(where: { albumLink(in: $0) != nil }) {
                album = (link["text"] as? String)?.trimmingCharacters(in: .whitespaces)
                albumId = albumLink(in: link)
            } else if let creditGroup, groups.indices.contains(creditGroup + 1),
                      let name = plainAlbumName(groups[creditGroup + 1]) {
                album = name
            }
        }
        let stats = itemStats(from: segments)
        return YouTubeMusicSong(
            videoId: videoId,
            title: flexText(flexColumns, index: 0) ?? "Unknown",
            artists: artists,
            album: album,
            albumId: albumId,
            thumbnailUrl: responsiveThumbnail(renderer),
            isExplicit: isExplicit(renderer),
            viewCount: stats.viewCount,
            year: stats.year,
            isVideo: stats.startsWithVideo,
            musicVideoType: VideoAvailability.rowMusicVideoType(renderer)
        )
    }

    /// Song from a two-row card: artists and album from the subtitle runs
    private static func twoRowSong(_ renderer: [String: Any], videoId: String) -> YouTubeMusicSong {
        var artists: [ArtistCredit] = []
        var album: String?
        var albumId: String?
        let runs = (renderer["subtitle"] as? [String: Any])?["runs"] as? [[String: Any]]
        if let runs {
            for run in runs {
                guard let text = run["text"] as? String else { continue }
                let trimmed = text.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty || trimmed == "•" { continue }
                if let browseId = InnerTubeDecode.string(at: ["navigationEndpoint", "browseEndpoint", "browseId"], in: run),
                   browseId.hasPrefix("MPREb_") {
                    album = trimmed
                    albumId = browseId
                }
            }
            artists = ArtistCredits.parse(runs: runs)
        }
        let texts = (runs ?? []).compactMap { ($0["text"] as? String)?.trimmingCharacters(in: .whitespaces) }
        var segments: [[String]] = [[]]
        for text in texts {
            if text == "•" || text == "·" {
                segments.append([])
            } else if !text.isEmpty {
                segments[segments.count - 1].append(text)
            }
        }
        let stats = itemStats(from: segments)
        return YouTubeMusicSong(
            videoId: videoId,
            title: InnerTubeJSON.runsText(renderer["title"] as? [String: Any]) ?? "Unknown",
            artists: artists,
            album: album,
            albumId: albumId,
            thumbnailUrl: twoRowThumbnail(renderer),
            isExplicit: isExplicit(renderer),
            viewCount: stats.viewCount,
            year: stats.year,
            isVideo: stats.startsWithVideo,
            musicVideoType: VideoAvailability.rowMusicVideoType(renderer)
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

// MARK: - Renderer fields

extension YouTubeMusicItemParser {
    /// Video id from the row itself, its playlist data, title run, play button or navigation endpoint
    static func videoId(of renderer: [String: Any]) -> String? {
        if let videoId = renderer["videoId"] as? String { return videoId }
        if let videoId = InnerTubeDecode.string(at: ["playlistItemData", "videoId"], in: renderer) { return videoId }
        if let flexColumns = renderer["flexColumns"] as? [[String: Any]],
           let column = flexColumns.first?["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any],
           let firstRun = ((column["text"] as? [String: Any])?["runs"] as? [[String: Any]])?.first,
           let videoId = InnerTubeDecode.string(at: ["navigationEndpoint", "watchEndpoint", "videoId"], in: firstRun) {
            return videoId
        }
        if let videoId = InnerTubeDecode.string(
            at: [
                "overlay", "musicItemThumbnailOverlayRenderer", "content", "musicPlayButtonRenderer",
                "playNavigationEndpoint", "watchEndpoint", "videoId"
            ],
            in: renderer
        ) {
            return videoId
        }
        return InnerTubeDecode.string(at: ["navigationEndpoint", "watchEndpoint", "videoId"], in: renderer)
    }

    /// Browse id of the renderer's own navigation endpoint
    static func browseId(of renderer: [String: Any]) -> String? {
        InnerTubeDecode.string(at: ["navigationEndpoint", "browseEndpoint", "browseId"], in: renderer)
    }

    /// Playlist id of the renderer's own watch endpoint
    static func watchPlaylistId(of renderer: [String: Any]) -> String? {
        InnerTubeDecode.string(at: ["navigationEndpoint", "watchEndpoint", "playlistId"], in: renderer)
    }

    /// `playlistSetVideoId` anywhere in the row, since its place varies by row shape
    static func setVideoId(in renderer: [String: Any]) -> String? {
        var stack: [Any] = [renderer]
        while let node = stack.popLast() {
            if let dict = node as? [String: Any] {
                if let setVideoId = dict["playlistSetVideoId"] as? String, !setVideoId.isEmpty {
                    return setVideoId
                }
                stack.append(contentsOf: dict.values)
            } else if let array = node as? [Any] {
                stack.append(contentsOf: array)
            }
        }
        return nil
    }

    static func twoRowThumbnail(_ renderer: [String: Any]) -> String? {
        if let url = InnerTubeJSON.nestedThumbnailURL(renderer) {
            return url
        }
        let musicThumb = (renderer["thumbnailRenderer"] as? [String: Any])?["musicThumbnailRenderer"] as? [String: Any]
        return musicThumb.flatMap { InnerTubeJSON.nestedThumbnailURL($0) }
    }

    static func responsiveThumbnail(_ renderer: [String: Any]) -> String? {
        guard let thumbnail = renderer["thumbnail"] as? [String: Any] else { return nil }
        if let musicThumb = thumbnail["musicThumbnailRenderer"] as? [String: Any],
           let url = InnerTubeJSON.nestedThumbnailURL(musicThumb) {
            return url
        }
        return InnerTubeJSON.lastThumbnailURL(thumbnail["thumbnails"] as? [[String: Any]])
    }

    /// Whole text of a flex column, every run joined
    static func flexText(_ flexColumns: [[String: Any]], index: Int) -> String? {
        InnerTubeJSON.runsText(flexColumnText(flexColumns, index: index))
    }

    /// Runs of a flex column, empty when absent
    static func flexTextRuns(_ flexColumns: [[String: Any]], index: Int) -> [[String: Any]] {
        (flexColumnText(flexColumns, index: index)?["runs"] as? [[String: Any]]) ?? []
    }

    private static func flexColumnText(_ flexColumns: [[String: Any]], index: Int) -> [String: Any]? {
        guard flexColumns.indices.contains(index) else { return nil }
        let column = flexColumns[index]
        let renderer = (column["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any])
            ?? (column["musicResponsiveListItemColumnRenderer"] as? [String: Any])
        return renderer?["text"] as? [String: Any]
    }

    /// Runs between "•" separators, blank runs dropped
    static func dotGroups(_ runs: [[String: Any]]) -> [[[String: Any]]] {
        var groups: [[[String: Any]]] = [[]]
        for run in runs {
            let trimmed = ((run["text"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
            if trimmed == "•" || trimmed == "·" {
                groups.append([])
            } else if !trimmed.isEmpty {
                groups[groups.count - 1].append(run)
            }
        }
        return groups.filter { !$0.isEmpty }
    }

    /// The album browse id a run links to, if it links an album
    private static func albumLink(in run: [String: Any]) -> String? {
        guard let browseId = InnerTubeDecode.string(at: ["navigationEndpoint", "browseEndpoint", "browseId"], in: run) else { return nil }
        let pageType = InnerTubeDecode.string(
            at: ["navigationEndpoint", "browseEndpoint", "browseEndpointContextSupportedConfigs", "browseEndpointContextMusicConfig", "pageType"],
            in: run
        )
        return browseId.hasPrefix("MPREb_") || pageType == "MUSIC_PAGE_TYPE_ALBUM" ? browseId : nil
    }

    /// An unlinked album name: one plain run that isn't a count, year or length
    private static func plainAlbumName(_ group: [[String: Any]]) -> String? {
        guard group.count == 1, group[0]["navigationEndpoint"] == nil,
              let text = (group[0]["text"] as? String)?.trimmingCharacters(in: .whitespaces),
              ArtistCredits.isArtistName(text), DurationFormat.parseSpoken(text) == nil else { return nil }
        return text
    }

    /// Trimmed run texts grouped between credit separators
    static func splitRunsBySeparator(_ runs: [[String: Any]]) -> [[String]] {
        let separators: Set<String> = ["•", "·", ",", "&", "and", "feat.", "ft.", "featuring"]
        var segments: [[String]] = []
        var current: [String] = []
        for run in runs {
            guard let text = run["text"] as? String else { continue }
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            if separators.contains(trimmed.lowercased()) {
                if !current.isEmpty {
                    segments.append(current)
                    current = []
                }
            } else if !trimmed.isEmpty {
                current.append(trimmed)
            }
        }
        if !current.isEmpty {
            segments.append(current)
        }
        return segments
    }

    private static func isExplicitBadge(_ badge: [String: Any]) -> Bool {
        InnerTubeDecode.string(at: ["musicInlineBadgeRenderer", "icon", "iconType"], in: badge) == "MUSIC_EXPLICIT_BADGE"
    }
}
