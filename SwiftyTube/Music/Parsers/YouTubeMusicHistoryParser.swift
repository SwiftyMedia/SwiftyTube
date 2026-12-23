//
//  YouTubeMusicHistoryParser.swift
//  SwiftyTube
//
//  Created by 686udjie on 30/11/2026.
//

import Foundation

/// One YouTube Music history row: the parsed song plus the `feedback` token
/// behind its "Remove from history" menu item.
public struct YouTubeMusicHistoryItem: Sendable, Hashable {
    public var song: ParsedSong
    public var removeToken: String?

    public init(song: ParsedSong, removeToken: String? = nil) {
        self.song = song
        self.removeToken = removeToken
    }
}

/// A `musicShelfRenderer` section — the feed groups rows by date
/// ("Today", "Last week", "November 2026", ...).
public struct YouTubeMusicHistorySection: Sendable, Hashable {
    public var title: String
    public var items: [YouTubeMusicHistoryItem]

    public init(title: String, items: [YouTubeMusicHistoryItem] = []) {
        self.title = title
        self.items = items
    }
}

/// One page of `FEmusic_history`.
public struct YouTubeMusicHistoryPage: Sendable, Hashable {
    public var sections: [YouTubeMusicHistorySection]
    public var continuation: String?

    public init(sections: [YouTubeMusicHistorySection] = [], continuation: String? = nil) {
        self.sections = sections
        self.continuation = continuation
    }
}

/// Parsers for the `FEmusic_history` browse response.
public enum YouTubeMusicHistoryParser: Sendable {
    public static func page(in page: JSONNode) -> YouTubeMusicHistoryPage {
        var sections: [YouTubeMusicHistorySection] = []
        page.forEach(["musicShelfRenderer"]) { shelf, _ in
            guard let title = shelf["title"]?.text else { return true }
            let items = shelf["contents"].elements.compactMap { row in
                LibraryBrowseParser.parseSong(row).map {
                    YouTubeMusicHistoryItem(song: $0, removeToken: row["musicResponsiveListItemRenderer"].flatMap(removeToken))
                }
            }
            if !items.isEmpty { sections.append(YouTubeMusicHistorySection(title: title, items: items)) }
            return true
        }
        return YouTubeMusicHistoryPage(
            sections: sections,
            continuation: LibraryBrowseParser.extractContinuationToken(from: page)
        )
    }

    /// The feedback token of the row menu's "Remove from history"
    static func removeToken(in row: JSONNode) -> String? {
        for entry in row.at("menu", "menuRenderer", "items").elements {
            guard let item = entry["menuServiceItemRenderer"], let label = item["text"]?.text,
                  label.localizedCaseInsensitiveContains("remove"),
                  label.localizedCaseInsensitiveContains("history") else { continue }
            return item.at("serviceEndpoint", "feedbackEndpoint", "feedbackToken")?.string
        }
        return nil
    }
}
