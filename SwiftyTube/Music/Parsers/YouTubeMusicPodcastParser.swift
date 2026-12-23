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
    public static func page(in json: JSONNode) -> YouTubeMusicPodcastPage {
        var page = YouTubeMusicPodcastPage(episodes: episodes(in: json), continuation: episodesContinuation(in: json))

        // Show pages put the full blurb in a top-level immersive header
        if let immersive = json.at("header", "musicImmersiveHeaderRenderer") {
            applyImmersiveHeader(immersive, to: &page)
        }
        let firstItem = BrowseLens.firstSectionItem(json)
        let section = (firstItem?.at("itemSectionRenderer", "contents")).elements.first ?? firstItem
        if let header = section?["musicResponsiveHeaderRenderer"]
            ?? json.at("header", "musicDetailHeaderRenderer")
            ?? json.at("header", "musicResponsiveHeaderRenderer") {
            applyResponsiveHeader(header, to: &page)
        }

        // Last resort: the description every browse page carries
        if page.descriptionText?.isEmpty != false {
            page.descriptionText = json.at("microformat", "microformatDataRenderer", "description")?.string
        }
        return page
    }

    /// Episodes of the secondary column's shelves, else of the single-column sections
    public static func episodes(in page: JSONNode) -> [YouTubeMusicEpisode] {
        let episodes = BrowseLens.secondarySections(page).flatMap(sectionEpisodes)
        return episodes.isEmpty ? (BrowseLens.browseSections(page) ?? []).flatMap(sectionEpisodes) : episodes
    }

    /// Next page of episodes: a shelf's `continuations` or a trailing continuation item
    public static func episodesContinuation(in page: JSONNode) -> String? {
        (BrowseLens.secondarySections(page) + (BrowseLens.browseSections(page) ?? []))
            .lazy.flatMap(shelves).compactMap(shelfContinuation).first
    }

    private static func shelfContinuation(_ item: JSONNode) -> String? {
        guard let shelf = item["musicShelfRenderer"] ?? item["musicPlaylistShelfRenderer"] else { return nil }
        return shelf.nextContinuation ?? YouTubeMusicShelfParser.shelfItems(shelf).lazy.compactMap {
            $0.at("continuationItemRenderer", "continuationEndpoint", "continuationCommand", "token")?.string
        }.first
    }

    /// An episode row (`musicMultiRowListItemRenderer`); nil without a video id
    public static func multiRowEpisode(_ row: JSONNode) -> YouTubeMusicEpisode? {
        guard let videoId = row.at("onTap", "watchEndpoint", "videoId")?.string else { return nil }
        // The progress bar is the most reliable length
        let duration = YouTubeMusicItemParser.progressDuration(row)
        let meta = subtitleMeta(row)
        return YouTubeMusicEpisode(
            videoId: videoId,
            title: row["title"]?.text ?? "Unknown",
            duration: duration == 0 ? meta.duration : duration,
            thumbnailUrl: row.thumbnailURL,
            publishDate: meta.publishDate,
            descriptionText: row["description"]?.text,
            viewsText: meta.viewsText
        )
    }
}

// MARK: - Header

extension YouTubeMusicPodcastParser {
    private static func applyImmersiveHeader(_ immersive: JSONNode, to page: inout YouTubeMusicPodcastPage) {
        page.title = immersive["title"]?.text
        page.thumbnailUrl = immersive.thumbnailURL
        page.descriptionText = descriptionText(in: immersive)
        page.author = YouTubeMusicItemParser.runTexts(immersive["subtitle"]).first
            ?? YouTubeMusicItemParser.runTexts(immersive["straplineTextOne"]).first
    }

    private static func applyResponsiveHeader(_ header: JSONNode, to page: inout YouTubeMusicPodcastPage) {
        page.title = header["title"]?.text ?? page.title
        page.thumbnailUrl = page.thumbnailUrl ?? header.thumbnailURL
        // An immersive blurb wins
        page.descriptionText = page.descriptionText ?? descriptionText(in: header) ?? header["descriptionText"]?.text

        for button in header["buttons"].elements {
            if button.at("toggleButtonRenderer", "isToggled")?.bool == true { page.isSubscribed = true }
            if let subscribed = button.at("subscribeButtonRenderer", "subscribed")?.bool { page.isSubscribed = subscribed }
        }
        applySubtitles(header, to: &page)
    }

    /// Usually nested one description shelf deeper
    private static func descriptionText(in header: JSONNode) -> String? {
        header.at("description", "musicDescriptionShelfRenderer", "description")?.text ?? header["description"]?.text
    }

    /// Author from the strapline or first subtitle run; blurb from a later subtitle run or the second subtitle
    private static func applySubtitles(_ header: JSONNode, to page: inout YouTubeMusicPodcastPage) {
        page.author = page.author ?? header.at("straplineTextOne", "runs").elements.first?["text"]?.string

        if page.author == nil || page.descriptionText == nil {
            for run in header.at("subtitle", "runs").elements {
                let text = run["text"]?.string?.trimmingCharacters(in: .whitespaces) ?? ""
                if text.isEmpty || text == "•" { continue }
                if page.author == nil {
                    page.author = text
                } else if page.descriptionText == nil, text.count > 3,
                          // The author repeated is no blurb
                          text.caseInsensitiveCompare(page.author ?? "") != .orderedSame {
                    page.descriptionText = text
                }
            }
        }

        if page.descriptionText == nil, let text = header["secondSubtitle"]?.text,
           !text.localizedCaseInsensitiveContains("episode") {
            page.descriptionText = text
        }
    }
}

// MARK: - Episodes

extension YouTubeMusicPodcastParser {
    /// A section's shelves, which an item section wraps one level deeper
    private static func shelves(_ section: JSONNode) -> [JSONNode] {
        section.at("itemSectionRenderer", "contents").map { Array($0.elements) } ?? [section]
    }

    private static func sectionEpisodes(_ section: JSONNode) -> [YouTubeMusicEpisode] {
        shelves(section).flatMap { item in
            let rows = item["musicShelfRenderer"].map(YouTubeMusicShelfParser.shelfItems)
                ?? Array(item.at("musicPlaylistShelfRenderer", "contents").elements)
            return rows.compactMap { row in
                row["musicMultiRowListItemRenderer"].flatMap(multiRowEpisode)
                    ?? row["musicResponsiveListItemRenderer"].flatMap(YouTubeMusicItemParser.episode)
            }
        }
    }

    /// Subtitle metadata of an episode row
    private struct EpisodeMeta {
        var publishDate: String?
        var viewsText: String?
        var duration = 0
    }

    /// Views, publish date and length from "17K views • 4 hr ago • 1 hr 23 mins"
    private static func subtitleMeta(_ row: JSONNode) -> EpisodeMeta {
        var meta = EpisodeMeta()
        for run in row.at("subtitle", "runs").elements {
            let text = run["text"]?.string?.trimmingCharacters(in: .whitespaces) ?? ""
            if text.isEmpty || text == "•" { continue }
            let lower = text.lowercased()
            if lower.contains("ago") {
                // A relative date, never a length
                meta.publishDate = meta.publishDate ?? text
            } else if text.contains(":") {
                if meta.duration == 0 { meta.duration = DurationFormat.parseClock(text) ?? 0 }
            } else if let spoken = DurationFormat.parseSpoken(text) {
                // A length, never a date
                if meta.duration == 0 { meta.duration = spoken }
            } else if lower.contains("view") || lower.contains("listening") || lower.contains("download") {
                meta.viewsText = text
            } else {
                meta.publishDate = meta.publishDate ?? text
            }
        }
        return meta
    }
}
