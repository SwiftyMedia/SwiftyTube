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
    public static func sections(in json: [String: Any]) -> [YouTubeMusicExploreSection] {
        guard let sections = BrowseLens.browseSections(json) else {
            let keys = (json["contents"] as? [String: Any])?.keys.sorted() ?? json.keys.sorted()
            SwiftyTubeLog.error("Explore parse failed: no section list, keys=\(keys)")
            return []
        }
        return sections.enumerated().compactMap { index, section in
            parseSection(section, index: index)
        }
    }

    private static func parseSection(_ section: [String: Any], index: Int) -> YouTubeMusicExploreSection? {
        if let carousel = section["musicCarouselShelfRenderer"] as? [String: Any] {
            return parseCarousel(carousel, index: index)
        }
        if let shelf = section["musicShelfRenderer"] as? [String: Any] {
            let title = InnerTubeJSON.runsText(
                InnerTubeDecode.dict(at: ["header", "musicShelfHeaderRenderer", "title"], in: shelf)
            ) ?? InnerTubeJSON.runsText(shelf["title"] as? [String: Any]) ?? "Songs"
            // Rows may sit in `content.musicShelfContentsRenderer` as well as `contents`
            return nonEmpty(title: title, kind: .rows, contents: YouTubeMusicShelfParser.shelfItemDicts(shelf))
        }
        if let immersive = section["musicImmersiveCarouselShelfRenderer"] as? [String: Any] {
            return nonEmpty(title: "Featured", kind: .cards, contents: immersive["contents"])
        }
        if let grid = section["gridRenderer"] as? [String: Any] {
            return nonEmpty(title: "More", kind: .cards, contents: grid["items"])
        }
        return nil
    }

    private static func nonEmpty(title: String, kind: YouTubeMusicExploreSection.Kind, contents: Any?) -> YouTubeMusicExploreSection? {
        let items = YouTubeMusicItemParser.items(in: contents as? [[String: Any]] ?? [])
        return items.isEmpty ? nil : YouTubeMusicExploreSection(title: title, kind: kind, items: items)
    }

    private static func parseCarousel(_ carousel: [String: Any], index: Int) -> YouTubeMusicExploreSection? {
        guard let basicHeader = InnerTubeDecode.dict(at: ["header", "musicCarouselShelfBasicHeaderRenderer"], in: carousel),
              let title = InnerTubeJSON.runsText(basicHeader["title"] as? [String: Any]) else { return nil }
        let headerBrowseId = headerBrowseId(basicHeader)
        let rawItems = carousel["contents"] as? [[String: Any]] ?? []

        // Moods and genres are browse shortcuts, not playable items
        if headerBrowseId == moodsAndGenresBrowseId {
            let moods = rawItems.compactMap { mood(from: $0, sectionIndex: index) }
            return moods.isEmpty ? nil : YouTubeMusicExploreSection(title: title, kind: .moods, moods: moods)
        }

        let items = YouTubeMusicItemParser.items(in: rawItems)
        guard !items.isEmpty else {
            if let first = rawItems.first {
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

    /// The title run's browse id, else the more-content button's
    private static func headerBrowseId(_ basicHeader: [String: Any]) -> String? {
        let firstRun = InnerTubeDecode.array(at: ["title", "runs"], in: basicHeader)?.first
        if let browseId = firstRun.flatMap({ InnerTubeDecode.string(at: ["navigationEndpoint", "browseEndpoint", "browseId"], in: $0) }) {
            return browseId
        }
        return InnerTubeDecode.string(
            at: ["moreContentButton", "buttonRenderer", "navigationEndpoint", "browseEndpoint", "browseId"],
            in: basicHeader
        )
    }

    private static func mood(from item: [String: Any], sectionIndex: Int) -> YouTubeMusicMood? {
        if let twoRow = item["musicTwoRowItemRenderer"] as? [String: Any],
           let title = InnerTubeJSON.runsText(twoRow["title"] as? [String: Any]) {
            return YouTubeMusicMood(title: title, params: moodParams(from: twoRow["navigationEndpoint"] as? [String: Any]))
        }
        if let button = item["musicNavigationButtonRenderer"] as? [String: Any],
           let title = InnerTubeJSON.runsText(button["buttonText"] as? [String: Any]) {
            return YouTubeMusicMood(title: title, params: moodParams(from: button["clickCommand"] as? [String: Any]))
        }
        SwiftyTubeLog.debug("Explore section[\(sectionIndex)] unparsed mood keys=\(item.keys.sorted())")
        return nil
    }

    private static func moodParams(from endpoint: [String: Any]?) -> String? {
        guard let browse = endpoint?["browseEndpoint"] as? [String: Any],
              browse["browseId"] as? String == moodsCategoryBrowseId else { return nil }
        return browse["params"] as? String
    }

    /// One-line fingerprint of an item no parser took
    private static func describeUnparsed(_ item: [String: Any]) -> String {
        guard let inner = item["musicTwoRowItemRenderer"] as? [String: Any]
                ?? item["musicResponsiveListItemRenderer"] as? [String: Any] else {
            return "keys=\(item.keys.sorted())"
        }
        let pageType = YouTubeMusicItemParser.pageType(of: inner) ?? "none"
        let watch = InnerTubeDecode.string(at: ["navigationEndpoint", "watchEndpoint", "videoId"], in: inner) ?? "none"
        let browse = YouTubeMusicItemParser.browseId(of: inner) ?? "none"
        return "renderer=\(item.keys.sorted()) pageType=\(pageType) watch=\(watch) browse=\(browse)"
    }
}
