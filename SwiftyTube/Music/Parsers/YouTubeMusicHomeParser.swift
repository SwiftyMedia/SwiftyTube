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
    public static func page(in page: JSONNode) -> YouTubeMusicHomePage? {
        BrowseLens.sectionList(page).map {
            YouTubeMusicHomePage(chips: chips(in: $0), sections: sections(in: $0), continuation: $0.nextContinuation)
        }
    }

    /// A continuation page's sections and next-page token; nil when it isn't a section list continuation
    public static func continuation(in page: JSONNode) -> YouTubeMusicHomePage? {
        page.at("continuationContents", "sectionListContinuation").map {
            YouTubeMusicHomePage(sections: sections(in: $0), continuation: $0.nextContinuation)
        }
    }

    /// Carousel sections of a section list, untitled or empty ones dropped
    static func sections(in sectionList: JSONNode) -> [YouTubeMusicSection] {
        sectionList["contents"].elements.compactMap { content in
            guard let carousel = content["musicCarouselShelfRenderer"],
                  let title = carousel.at("header", "musicCarouselShelfBasicHeaderRenderer", "title")?.text else { return nil }
            let items = YouTubeMusicItemParser.items(in: carousel["contents"].elements)
            return items.isEmpty ? nil : YouTubeMusicSection(title: title, items: items)
        }
    }

    private static func chips(in sectionList: JSONNode) -> [YouTubeMusicChip] {
        sectionList.at("header", "chipCloudRenderer", "chips").elements.compactMap { item in
            item["chipCloudChipRenderer"].map { chip in
                YouTubeMusicChip(
                    title: chip["text"]?.text ?? "",
                    params: chip.at("navigationEndpoint", "browseEndpoint", "params")?.string
                )
            }
        }
    }
}
