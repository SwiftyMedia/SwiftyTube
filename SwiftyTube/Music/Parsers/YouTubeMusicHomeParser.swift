//
//  YouTubeMusicHomeParser.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation

/// Parses `FEmusic_home` browse responses and their continuation pages
public enum YouTubeMusicHomeParser: Sendable {
    /// First home page: chips, carousel sections and the next-page token; nil without a section list
    public static func page(in json: [String: Any]) -> YouTubeMusicHomePage? {
        guard let sectionList = BrowseLens.sectionList(json) else { return nil }
        return YouTubeMusicHomePage(
            chips: chips(in: sectionList),
            sections: sections(in: sectionList),
            continuation: InnerTubeDecode.continuationToken(in: sectionList)
        )
    }

    /// A continuation page's sections and next-page token; nil when it isn't a section list continuation
    public static func continuation(in json: [String: Any]) -> YouTubeMusicHomePage? {
        guard let sectionList = InnerTubeDecode.dict(at: ["continuationContents", "sectionListContinuation"], in: json) else {
            return nil
        }
        return YouTubeMusicHomePage(
            sections: sections(in: sectionList),
            continuation: InnerTubeDecode.continuationToken(in: sectionList)
        )
    }

    /// Carousel sections of a section list, untitled or empty ones dropped
    static func sections(in sectionList: [String: Any]) -> [YouTubeMusicSection] {
        let contents = sectionList["contents"] as? [[String: Any]] ?? []
        return contents.compactMap { content in
            guard let carousel = content["musicCarouselShelfRenderer"] as? [String: Any],
                  let title = carouselTitle(carousel) else { return nil }
            let items = YouTubeMusicItemParser.items(in: carousel["contents"] as? [[String: Any]] ?? [])
            guard !items.isEmpty else { return nil }
            return YouTubeMusicSection(title: title, items: items)
        }
    }

    /// Title of a carousel's basic header
    static func carouselTitle(_ carousel: [String: Any]) -> String? {
        let header = InnerTubeDecode.dict(at: ["header", "musicCarouselShelfBasicHeaderRenderer"], in: carousel)
        return InnerTubeJSON.runsText(header?["title"] as? [String: Any])
    }

    private static func chips(in sectionList: [String: Any]) -> [YouTubeMusicChip] {
        let chips = InnerTubeDecode.array(at: ["header", "chipCloudRenderer", "chips"], in: sectionList) ?? []
        return chips.compactMap { chip in
            guard let renderer = chip["chipCloudChipRenderer"] as? [String: Any] else { return nil }
            return YouTubeMusicChip(
                title: InnerTubeJSON.runsText(renderer["text"] as? [String: Any]) ?? "",
                params: InnerTubeDecode.string(at: ["navigationEndpoint", "browseEndpoint", "params"], in: renderer)
            )
        }
    }
}
