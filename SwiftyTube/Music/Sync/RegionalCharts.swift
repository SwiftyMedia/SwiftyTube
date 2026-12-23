//
//  RegionalCharts.swift
//  SwiftyTube
//
//  Created by 686udjie on 09/10/2026.
//

import Foundation

/// Country-scoped charts lookups (`FEmusic_charts`).
public enum RegionalCharts: Sendable {
    /// Playlist id behind the region's Trending shelf: prefers a "Trending N
    /// <Country>" playlist, then the daily chart, then the first playlist
    /// entry found.
    public static func trendingPlaylistId(
        country: String,
        using client: InnerTubeClient
    ) async throws -> String {
        let page = try await client.browseNode(
            browseId: "FEmusic_charts",
            formData: ["selectedValues": [country]]
        )
        guard let id = selectTrending(from: playlistEntries(in: page)) else {
            throw InnerTubeError.invalidResponse
        }
        return id
    }

    /// Pure selection step, factored out for tests.
    static func selectTrending(from entries: [(id: String, title: String)]) -> String? {
        if let trending = entries.first(where: { $0.title.localizedCaseInsensitiveContains("Trending") }) {
            return trending.id
        }
        if let daily = entries.first(where: { $0.title.localizedCaseInsensitiveContains("Daily Top") }) {
            return daily.id
        }
        return entries.first?.id
    }

    /// `(browseId, title)` of every playlist entry across charts carousels.
    static func playlistEntries(in page: JSONNode) -> [(id: String, title: String)] {
        (BrowseLens.browseSections(page) ?? []).flatMap { section -> [(id: String, title: String)] in
            let content = section.at("itemSectionRenderer", "contents").elements.first ?? section
            return content.at("musicCarouselShelfRenderer", "contents").elements.compactMap { item in
                let card = item["musicTwoRowItemRenderer"], row = item["musicResponsiveListItemRenderer"]
                if let card, let id = playlistId(in: card), let title = card["title"]?.text { return (id, title) }
                guard let row, let id = playlistId(in: row), let title = row.flexColumn(0)?.text else { return nil }
                return (id, title)
            }
        }
    }

    private static func playlistId(in item: JSONNode) -> String? {
        if let id = item.browseId, id.hasPrefix("VL") { return id }
        return YouTubeMusicItemParser.watchPlaylistId(of: item).flatMap { $0.hasPrefix("VL") || $0.hasPrefix("PL") ? $0 : nil }
    }
}
