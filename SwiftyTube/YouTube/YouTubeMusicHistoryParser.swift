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
    public static func page(in json: [String: Any]) -> YouTubeMusicHistoryPage {
        var sections: [YouTubeMusicHistorySection] = []
        YouTubeFeedParser.walk(json) { shelf, key in
            guard key == "musicShelfRenderer",
                  let title = shelfTitle(shelf) else { return }
            var items: [YouTubeMusicHistoryItem] = []
            for entry in (shelf["contents"] as? [[String: Any]]) ?? [] {
                guard let song = LibraryBrowseParser.parseSong(entry) else { continue }
                let renderer = entry["musicResponsiveListItemRenderer"] as? [String: Any] ?? [:]
                items.append(YouTubeMusicHistoryItem(song: song, removeToken: removeToken(in: renderer)))
            }
            if !items.isEmpty {
                sections.append(YouTubeMusicHistorySection(title: title, items: items))
            }
        }
        return YouTubeMusicHistoryPage(
            sections: sections,
            continuation: LibraryBrowseParser.extractContinuationToken(from: json)
        )
    }

    private static func shelfTitle(_ shelf: [String: Any]) -> String? {
        guard let title = shelf["title"] as? [String: Any] else { return nil }
        if let text = title["simpleText"] as? String, !text.isEmpty { return text }
        let runs = (title["runs"] as? [[String: Any]]) ?? []
        let joined = runs.compactMap { $0["text"] as? String }.joined()
        return joined.isEmpty ? nil : joined
    }

    /// Row menu is `menu.menuRenderer.items[]`; the "Remove from history"
    /// `menuServiceItemRenderer` carries a `feedbackEndpoint` token.
    static func removeToken(in renderer: [String: Any]) -> String? {
        let menu = InnerTubeDecode.dict(at: ["menu", "menuRenderer"], in: renderer)
        for entry in (menu?["items"] as? [[String: Any]]) ?? [] {
            guard let item = entry["menuServiceItemRenderer"] as? [String: Any],
                  let runs = InnerTubeDecode.dict(at: ["text"], in: item)?["runs"] as? [[String: Any]] else { continue }
            let label = runs.compactMap { $0["text"] as? String }.joined()
            guard label.localizedCaseInsensitiveContains("remove"),
                  label.localizedCaseInsensitiveContains("history") else { continue }
            return InnerTubeDecode.string(
                at: ["serviceEndpoint", "feedbackEndpoint", "feedbackToken"], in: item)
        }
        return nil
    }
}
