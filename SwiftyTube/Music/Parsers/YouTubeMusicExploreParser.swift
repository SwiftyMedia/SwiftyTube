//
//  YouTubeMusicExploreParser.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation

/// Parses `FEmusic_explore` and mood category pages into shelves
public enum YouTubeMusicExploreParser: Sendable {
    /// Browse id of the Explore tab
    public static let exploreBrowseId = "FEmusic_explore"
    /// Browse id a mood or genre tile opens with its params
    public static let moodsCategoryBrowseId = "FEmusic_moods_and_genres_category"
    private static let moodsAndGenresBrowseId = "FEmusic_moods_and_genres"

    /// Shelves in page order; unknown or empty shelves are dropped
    public static func sections(in page: JSONNode) -> [YouTubeMusicExploreSection] {
        guard let sections = BrowseLens.browseSections(page) else {
            let keys = (page["contents"] ?? page).members.map(\.key).sorted()
            SwiftyTubeLog.error("Explore parse failed: no section list, keys=\(keys)")
            return []
        }
        return sections.enumerated().compactMap { index, section in
            parseSection(section, index: index)
        }
    }

    private static func parseSection(_ section: JSONNode, index: Int) -> YouTubeMusicExploreSection? {
        if let carousel = section["musicCarouselShelfRenderer"] {
            return parseCarousel(carousel, index: index)
        }
        if let shelf = section["musicShelfRenderer"] {
            let title = shelf.at("header", "musicShelfHeaderRenderer", "title")?.text ?? shelf["title"]?.text ?? "Songs"
            return nonEmpty(title: title, kind: .rows, contents: YouTubeMusicShelfParser.shelfItems(shelf))
        }
        if let immersive = section["musicImmersiveCarouselShelfRenderer"] {
            return nonEmpty(title: "Featured", kind: .cards, contents: immersive["contents"].elements)
        }
        if let grid = section["gridRenderer"] {
            return nonEmpty(title: "More", kind: .cards, contents: grid["items"].elements)
        }
        return nil
    }

    private static func nonEmpty(
        title: String, kind: YouTubeMusicExploreSection.Kind, contents: some Sequence<JSONNode>
    ) -> YouTubeMusicExploreSection? {
        let items = YouTubeMusicItemParser.items(in: contents)
        return items.isEmpty ? nil : YouTubeMusicExploreSection(title: title, kind: kind, items: items)
    }

    private static func parseCarousel(_ carousel: JSONNode, index: Int) -> YouTubeMusicExploreSection? {
        guard let header = carousel.at("header", "musicCarouselShelfBasicHeaderRenderer"),
              let title = header["title"]?.text else { return nil }
        let headerBrowseId = header.at("title", "runs").elements.first?.browseId
            ?? header.at("moreContentButton", "buttonRenderer")?.browseId
        let contents = carousel["contents"].elements

        // Moods and genres are browse shortcuts, not playable items
        if headerBrowseId == moodsAndGenresBrowseId {
            let moods = contents.compactMap { mood(from: $0, sectionIndex: index) }
            return moods.isEmpty ? nil : YouTubeMusicExploreSection(title: title, kind: .moods, moods: moods)
        }

        let items = YouTubeMusicItemParser.items(in: contents)
        guard !items.isEmpty else {
            if let first = contents.first {
                SwiftyTubeLog.debug("Explore section[\(index)] '\(title)' dropped: \(describeUnparsed(first))")
            }
            return nil
        }

        // Video and chart shelves, and song-only shelves, render as rows
        let isRows = headerBrowseId == "FEmusic_new_releases_videos"
            || headerBrowseId?.hasPrefix("VLPL") == true
            || headerBrowseId?.hasPrefix("VLOLA") == true
            || items.allSatisfy { if case .song = $0 { true } else { false } }
        return YouTubeMusicExploreSection(title: title, kind: isRows ? .rows : .cards, items: items)
    }

    private static func mood(from item: JSONNode, sectionIndex: Int) -> YouTubeMusicMood? {
        if let card = item["musicTwoRowItemRenderer"], let title = card["title"]?.text {
            return YouTubeMusicMood(title: title, params: moodParams(from: card["navigationEndpoint"]))
        }
        if let button = item["musicNavigationButtonRenderer"], let title = button["buttonText"]?.text {
            return YouTubeMusicMood(title: title, params: moodParams(from: button["clickCommand"]))
        }
        SwiftyTubeLog.debug("Explore section[\(sectionIndex)] unparsed mood keys=\(item.members.map(\.key).sorted())")
        return nil
    }

    private static func moodParams(from endpoint: JSONNode?) -> String? {
        let browse = endpoint?["browseEndpoint"]
        return browse?["browseId"]?.string == moodsCategoryBrowseId ? browse?["params"]?.string : nil
    }

    /// One-line fingerprint of an item no parser took
    private static func describeUnparsed(_ item: JSONNode) -> String {
        let keys = item.members.map(\.key).sorted()
        guard let inner = item["musicTwoRowItemRenderer"] ?? item["musicResponsiveListItemRenderer"] else { return "keys=\(keys)" }
        let pageType = YouTubeMusicItemParser.pageType(of: inner) ?? "none"
        let watch = inner.at("navigationEndpoint", "watchEndpoint", "videoId")?.string ?? "none"
        return "renderer=\(keys) pageType=\(pageType) watch=\(watch) browse=\(inner.browseId ?? "none")"
    }
}
