//
//  YouTubeMusicPodcastParser.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation

/// Parses a podcast show browse response (`MPSP…`) into its header and episodes
public enum YouTubeMusicPodcastParser: Sendable {
    /// Header from the immersive, responsive and microformat sources; episodes from every episode shelf
    public static func page(in json: [String: Any]) -> YouTubeMusicPodcastPage {
        var page = YouTubeMusicPodcastPage(episodes: episodes(in: json), continuation: episodesContinuation(in: json))

        // Show pages put the full blurb in a top-level immersive header
        if let immersive = InnerTubeDecode.dict(at: ["header", "musicImmersiveHeaderRenderer"], in: json) {
            applyImmersiveHeader(immersive, to: &page)
        }
        let firstItem = BrowseLens.firstSectionItem(json)
        let section = firstItem
            .flatMap { InnerTubeDecode.array(at: ["itemSectionRenderer", "contents"], in: $0)?.first }
            ?? firstItem
        let topHeader = json["header"] as? [String: Any]
        if let renderer = section?["musicResponsiveHeaderRenderer"] as? [String: Any]
            ?? topHeader?["musicDetailHeaderRenderer"] as? [String: Any]
            ?? topHeader?["musicResponsiveHeaderRenderer"] as? [String: Any] {
            applyResponsiveHeader(renderer, to: &page)
        }

        // Last resort: the microformat description every browse page carries
        if page.descriptionText?.isEmpty != false {
            page.descriptionText = InnerTubeDecode.string(at: ["microformat", "microformatDataRenderer", "description"], in: json)
        }
        return page
    }

    /// Episodes of the secondary column's shelves, else of the single-column sections
    public static func episodes(in json: [String: Any]) -> [YouTubeMusicEpisode] {
        let secondary = InnerTubeDecode.array(
            at: ["contents", "twoColumnBrowseResultsRenderer", "secondaryContents", "sectionListRenderer", "contents"],
            in: json
        )
        var episodes = (secondary ?? []).flatMap(sectionEpisodes)
        if episodes.isEmpty, let sections = BrowseLens.browseSections(json) {
            episodes = sections.flatMap(sectionEpisodes)
        }
        return episodes
    }

    /// Next page of episodes: a shelf's `continuations` or a trailing continuation item
    public static func episodesContinuation(in json: [String: Any]) -> String? {
        let secondary = InnerTubeDecode.array(
            at: ["contents", "twoColumnBrowseResultsRenderer", "secondaryContents", "sectionListRenderer", "contents"],
            in: json
        )
        for sections in [secondary, BrowseLens.browseSections(json)].compactMap({ $0 }) {
            for section in sections {
                let shelves = InnerTubeDecode.array(at: ["itemSectionRenderer", "contents"], in: section) ?? [section]
                if let token = shelves.lazy.compactMap(shelfContinuation).first { return token }
            }
        }
        return nil
    }

    private static func shelfContinuation(_ shelf: [String: Any]) -> String? {
        let renderer = shelf["musicShelfRenderer"] as? [String: Any] ?? shelf["musicPlaylistShelfRenderer"] as? [String: Any]
        guard let renderer else { return nil }
        if let token = InnerTubeDecode.continuationToken(in: renderer) { return token }
        return YouTubeMusicShelfParser.shelfItemDicts(renderer).lazy.compactMap { item in
            InnerTubeDecode.string(at: ["continuationItemRenderer", "continuationEndpoint", "continuationCommand", "token"], in: item)
        }.first
    }

    /// An episode row (`musicMultiRowListItemRenderer`); nil without a video id
    public static func multiRowEpisode(_ renderer: [String: Any]) -> YouTubeMusicEpisode? {
        guard let videoId = InnerTubeDecode.string(at: ["onTap", "watchEndpoint", "videoId"], in: renderer) else { return nil }
        var duration = progressDuration(renderer)
        let meta = subtitleMeta(renderer, fallbackDuration: duration == 0)
        if duration == 0 { duration = meta.duration }
        let thumbnails = InnerTubeDecode.array(at: ["thumbnail", "musicThumbnailRenderer", "thumbnail", "thumbnails"], in: renderer)
        return YouTubeMusicEpisode(
            videoId: videoId,
            title: InnerTubeJSON.runsText(renderer["title"] as? [String: Any]) ?? "Unknown",
            duration: duration,
            thumbnailUrl: thumbnails?.last?["url"] as? String,
            publishDate: meta.publishDate,
            descriptionText: InnerTubeJSON.runsText(renderer["description"] as? [String: Any])
                ?? renderer["description"] as? String,
            viewsText: meta.viewsText
        )
    }
}

// MARK: - Header

extension YouTubeMusicPodcastParser {
    private static func applyImmersiveHeader(_ immersive: [String: Any], to page: inout YouTubeMusicPodcastPage) {
        page.title = InnerTubeJSON.runsText(immersive["title"] as? [String: Any]) ?? page.title
        if page.thumbnailUrl == nil {
            page.thumbnailUrl = InnerTubeJSON.musicThumbnailURL(immersive)
        }
        if let description = immersive["description"] as? [String: Any],
           let text = InnerTubeJSON.runsText(InnerTubeDecode.dict(at: ["musicDescriptionShelfRenderer", "description"], in: description))
            ?? InnerTubeJSON.runsText(description),
           !text.isEmpty {
            page.descriptionText = text
        }
        if page.author == nil {
            page.author = InnerTubeJSON.runsTexts(immersive["subtitle"] as? [String: Any]).first
                ?? InnerTubeJSON.runsTexts(immersive["straplineTextOne"] as? [String: Any]).first
        }
    }

    private static func applyResponsiveHeader(_ renderer: [String: Any], to page: inout YouTubeMusicPodcastPage) {
        page.title = InnerTubeJSON.runsText(renderer["title"] as? [String: Any]) ?? page.title
        page.thumbnailUrl = page.thumbnailUrl ?? InnerTubeJSON.musicThumbnailURL(renderer)

        // Usually nested as description.musicDescriptionShelfRenderer.description; an immersive blurb wins
        if page.descriptionText == nil {
            page.descriptionText = InnerTubeJSON.runsText(
                InnerTubeDecode.dict(at: ["description", "musicDescriptionShelfRenderer", "description"], in: renderer)
            )
                ?? InnerTubeJSON.runsText(renderer["description"] as? [String: Any])
                ?? InnerTubeJSON.runsText(renderer["descriptionText"] as? [String: Any])
                ?? renderer["description"] as? String
        }

        for button in renderer["buttons"] as? [[String: Any]] ?? [] {
            if InnerTubeDecode.value(at: ["toggleButtonRenderer", "isToggled"], in: button) as? Bool == true {
                page.isSubscribed = true
            }
            if let subscribed = InnerTubeDecode.value(at: ["subscribeButtonRenderer", "subscribed"], in: button) as? Bool {
                page.isSubscribed = subscribed
            }
        }
        applySubtitles(renderer, to: &page)
    }

    /// Author from the strapline or first subtitle run; blurb from a later subtitle run or the second subtitle
    private static func applySubtitles(_ renderer: [String: Any], to page: inout YouTubeMusicPodcastPage) {
        if page.author == nil,
           let text = InnerTubeDecode.array(at: ["straplineTextOne", "runs"], in: renderer)?.first?["text"] as? String {
            page.author = text
        }

        if page.author == nil || page.descriptionText == nil,
           let runs = InnerTubeDecode.array(at: ["subtitle", "runs"], in: renderer) {
            for run in runs {
                guard let text = run["text"] as? String else { continue }
                let trimmed = text.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty || trimmed == "•" { continue }
                if page.author == nil {
                    page.author = trimmed
                } else if trimmed.caseInsensitiveCompare(page.author ?? "") == .orderedSame {
                    // The author repeated is no blurb
                    continue
                } else if page.descriptionText == nil, trimmed.count > 3 {
                    page.descriptionText = trimmed
                }
            }
        }

        if page.descriptionText == nil,
           let text = InnerTubeJSON.runsText(renderer["secondSubtitle"] as? [String: Any]),
           !text.isEmpty,
           !text.localizedCaseInsensitiveContains("episode") {
            page.descriptionText = text
        }
    }
}

// MARK: - Episodes

extension YouTubeMusicPodcastParser {
    /// Episodes of a section, looking inside item sections
    private static func sectionEpisodes(_ section: [String: Any]) -> [YouTubeMusicEpisode] {
        if let inner = InnerTubeDecode.array(at: ["itemSectionRenderer", "contents"], in: section) {
            return inner.flatMap(shelfEpisodes)
        }
        return shelfEpisodes(section)
    }

    private static func shelfEpisodes(_ shelf: [String: Any]) -> [YouTubeMusicEpisode] {
        // Music shelves may nest rows in `content.musicShelfContentsRenderer`
        let rows = (shelf["musicShelfRenderer"] as? [String: Any]).map(YouTubeMusicShelfParser.shelfItemDicts)
            ?? InnerTubeDecode.array(at: ["musicPlaylistShelfRenderer", "contents"], in: shelf)
            ?? []
        return rows.compactMap { row in
            if let multiRow = row["musicMultiRowListItemRenderer"] as? [String: Any],
               let episode = multiRowEpisode(multiRow) {
                return episode
            }
            return (row["musicResponsiveListItemRenderer"] as? [String: Any]).flatMap(YouTubeMusicItemParser.episode)
        }
    }

    /// Length from the playback progress renderer, the most reliable source
    private static func progressDuration(_ renderer: [String: Any]) -> Int {
        guard let text = InnerTubeJSON.runsText(
            InnerTubeDecode.dict(at: ["playbackProgress", "musicPlaybackProgressRenderer", "durationText"], in: renderer)
        ), !text.isEmpty else { return 0 }
        return DurationFormat.parseClock(text) ?? DurationFormat.parseSpoken(text) ?? 0
    }

    /// Subtitle metadata of an episode row
    private struct EpisodeMeta {
        var publishDate: String?
        var viewsText: String?
        var duration = 0
    }

    /// Views, publish date and length from "17K views • 4 hr ago • 1 hr 23 mins"
    private static func subtitleMeta(_ renderer: [String: Any], fallbackDuration: Bool) -> EpisodeMeta {
        var meta = EpisodeMeta()
        for run in InnerTubeDecode.array(at: ["subtitle", "runs"], in: renderer) ?? [] {
            guard let text = run["text"] as? String else { continue }
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed == "•" { continue }
            let lower = trimmed.lowercased()
            if lower.contains("ago") {
                // A relative date, never a length
                if meta.publishDate == nil { meta.publishDate = trimmed }
            } else if trimmed.contains(":") {
                if fallbackDuration, meta.duration == 0 { meta.duration = DurationFormat.parseClock(trimmed) ?? 0 }
            } else if let spoken = DurationFormat.parseSpoken(trimmed) {
                // A length, never a date; used only when the progress bar has none
                if fallbackDuration, meta.duration == 0 { meta.duration = spoken }
            } else if lower.contains("view") || lower.contains("listening") || lower.contains("download") {
                meta.viewsText = trimmed
            } else if meta.publishDate == nil {
                meta.publishDate = trimmed
            }
        }
        return meta
    }
}
