//
//  LibraryBrowseParser.swift
//  SwiftyTube
//
//  Created by 686udjie on 09/10/2026.
//

import Foundation

/// Parses the rows and cards of library pages into the shapes the library sync stores
public enum LibraryBrowseParser: Sendable {
    private static let shelfNames: [StaticString] = ["musicShelfRenderer", "gridRenderer", "musicPlaylistShelfRenderer"]
    private static let continuationNames: [StaticString] = [
        "musicShelfContinuation", "gridContinuation", "musicPlaylistShelfContinuation"
    ]

    /// The rows of the page's first shelf or of a continuation; nil when it has neither
    public static func extractItems(from page: JSONNode) -> [JSONNode]? {
        for sections in sectionLists(in: page) {
            guard let section = sections.first else { continue }
            let content = section.at("itemSectionRenderer", "contents").elements.first ?? section
            for name in shelfNames {
                if let items = content[name].flatMap(items) { return items }
            }
        }
        let next = page["continuationContents"]
        return continuationNames.lazy.compactMap { next?[$0].flatMap(items) }.first
    }

    public static func extractContinuationToken(from page: JSONNode) -> String? {
        for section in sectionLists(in: page).joined() {
            let content = section.at("itemSectionRenderer", "contents").elements.first
            let shelf = shelfNames.lazy.compactMap { content?[$0] }.first ?? section
            if let token = shelf.nextContinuation { return token }
        }
        let next = page["continuationContents"]
        return continuationNames.lazy.compactMap { next?[$0]?.nextContinuation }.first
    }

    /// Where library pages keep their sections: the first tab, a playlist's second column, or right under `contents`
    private static func sectionLists(in page: JSONNode) -> [[JSONNode]] {
        [BrowseLens.browseSections(page) ?? [], BrowseLens.secondarySections(page), Array(page["contents"].elements)]
    }

    private static func items(of shelf: JSONNode) -> [JSONNode]? {
        (shelf["contents"] ?? shelf["items"]).map { Array($0.elements) }
    }
}

// MARK: - Row fields

extension LibraryBrowseParser {
    private static func firstRun(_ text: JSONNode?) -> String? {
        (text?["runs"]).elements.first?["text"]?.string
    }

    private static func runs(_ text: JSONNode?) -> [String] {
        (text?["runs"]).elements.compactMap { $0["text"]?.string }
    }

    /// The page a card opens, else the playlist it plays
    private static func cardId(_ card: JSONNode, in item: JSONNode) -> String? {
        card.browseId ?? YouTubeMusicItemParser.watchPlaylistId(of: card)
            ?? item.browseId ?? YouTubeMusicItemParser.watchPlaylistId(of: item)
    }

    private struct LibraryToggle {
        var addToken: String?
        var removeToken: String?
        var isToggled = false
    }

    /// The row menu's "Save to library" toggle
    private static func libraryToggle(_ row: JSONNode) -> LibraryToggle {
        for item in row.at("menu", "menuRenderer", "items").elements {
            guard let toggle = item["toggleMenuServiceItemRenderer"] else { continue }
            let add = toggle.at("defaultServiceEndpoint", "feedbackEndpoint", "feedbackToken")?.string
            let remove = toggle.at("toggledServiceEndpoint", "feedbackEndpoint", "feedbackToken")?.string
            guard add != nil || remove != nil else { continue }
            let icon = toggle.at("defaultIcon", "iconType")?.string ?? ""
            return LibraryToggle(addToken: add, removeToken: remove, isToggled: icon.contains("REMOVE") || icon == "CHECK_CHECK")
        }
        return LibraryToggle()
    }

    /// Seconds from the first badge, else a clock in the byline
    private static func duration(_ row: JSONNode, byline: [String]) -> Int {
        let text = firstRun(row["badges"].elements.first?.at("musicInlineBadgeRenderer", "text"))
            ?? byline.first { $0.contains(":") && $0.count <= 8 }
        return text.flatMap { DurationFormat.parseClock($0) ?? Int($0) } ?? 0
    }

    /// Byline runs that don't name an artist
    private static let bylineLabels: Set<String> = [
        "", "•", "song", "video", "track", "music", "podcast", "episode", ",", "&", "and", "feat.", "ft.", "featuring"
    ]
    private static let bylineCount = try? NSRegularExpression(
        pattern: #"^\d+(\.\d+)?[KMBT]?\s*(views|downloads|listeners|subscribers)$"#, options: .caseInsensitive
    )

    private static func isArtist(_ run: String) -> Bool {
        let text = run.trimmingCharacters(in: .whitespaces).lowercased()
        return !bylineLabels.contains(text) && !text.hasPrefix("http")
            && bylineCount?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) == nil
    }
}

// MARK: - Items

extension LibraryBrowseParser {
    public static func parseSong(_ item: JSONNode) -> ParsedSong? {
        guard let row = item["musicResponsiveListItemRenderer"],
              let videoId = row["videoId"]?.string ?? row.at("playlistItemData", "videoId")?.string
                ?? row.at("navigationEndpoint", "watchEndpoint", "videoId")?.string else { return nil }
        let byline = runs(row.flexColumn(1))
        let toggle = libraryToggle(row)
        return ParsedSong(
            videoId: videoId,
            title: firstRun(row.flexColumn(0)) ?? "Unknown",
            artists: byline.filter(isArtist),
            artistIds: [],
            album: runs(row.flexColumn(2)).first { $0 != " • " && !$0.hasPrefix("http") },
            albumId: nil,
            duration: duration(row, byline: byline),
            thumbnailUrl: YouTubeMusicItemParser.thumbnail(of: row),
            isLiked: toggle.isToggled,
            libraryAddToken: toggle.addToken,
            libraryRemoveToken: toggle.removeToken
        )
    }

    public static func parseAlbum(_ item: JSONNode) -> ParsedAlbum? {
        if let row = item["musicResponsiveListItemRenderer"], let id = row.browseId {
            let byline = runs(row.flexColumn(1))
            let count = byline.last { $0.contains("song") || $0.contains("Songs") || $0.contains("tracks") }
            let length = byline.last { $0.contains(":") }
            return ParsedAlbum(
                browseId: id,
                title: firstRun(row.flexColumn(0)) ?? "Unknown",
                artist: byline.first { $0 != " • " && !$0.hasPrefix("http") },
                thumbnailUrl: YouTubeMusicItemParser.thumbnail(of: row),
                songCount: count?.split(separator: " ").first.flatMap { Int($0) } ?? 0,
                duration: length.flatMap { DurationFormat.parseClock($0) ?? Int($0) } ?? 0,
                playlistId: YouTubeMusicItemParser.watchPlaylistId(of: row)
            )
        }
        guard let card = item["musicTwoRowItemRenderer"], let id = cardId(card, in: item) else { return nil }
        return ParsedAlbum(
            browseId: id,
            title: firstRun(card["title"]) ?? "Unknown",
            artist: firstRun(card["subtitle"]),
            thumbnailUrl: YouTubeMusicItemParser.thumbnail(of: card),
            songCount: 0,
            duration: 0,
            playlistId: nil
        )
    }

    public static func parseArtist(_ item: JSONNode) -> ParsedArtist? {
        parseSubscription(item).map {
            ParsedArtist(
                browseId: $0.id, name: $0.name, thumbnailUrl: $0.artwork, isSubscribed: $0.isToggled ?? false, channelId: $0.id
            )
        }
    }

    public static func parsePodcast(_ item: JSONNode) -> ParsedPodcast? {
        // Only podcasts you follow come as cards
        parseSubscription(item).map {
            ParsedPodcast(browseId: $0.id, name: $0.name, thumbnailUrl: $0.artwork, isSubscribed: $0.isToggled ?? true)
        }
    }

    public static func parsePlaylist(_ item: JSONNode) -> ParsedPlaylist? {
        parseSubscription(item).map { playlist in
            let byline = runs(item["musicResponsiveListItemRenderer"]?.flexColumn(1))
            return ParsedPlaylist(
                browseId: playlist.id,
                title: playlist.name,
                songCount: byline.lazy.compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }.first,
                thumbnailUrl: playlist.artwork
            )
        }
    }

    /// What a row or card for a page has in common; `isToggled` is nil for cards, which have no library toggle
    private struct Subscription {
        var id: String
        var name: String
        var artwork: String?
        var isToggled: Bool?
    }

    private static func parseSubscription(_ item: JSONNode) -> Subscription? {
        if let row = item["musicResponsiveListItemRenderer"], let id = row.browseId {
            return Subscription(
                id: id,
                name: firstRun(row.flexColumn(0)) ?? "Unknown",
                artwork: YouTubeMusicItemParser.thumbnail(of: row),
                isToggled: libraryToggle(row).isToggled
            )
        }
        guard let card = item["musicTwoRowItemRenderer"], let id = cardId(card, in: item) else { return nil }
        return Subscription(
            id: id, name: firstRun(card["title"]) ?? "Unknown", artwork: YouTubeMusicItemParser.thumbnail(of: card), isToggled: nil
        )
    }
}

// MARK: - Pages

extension LibraryBrowseParser {
    public static func parseSongs(from page: JSONNode) -> [ParsedSong] {
        (extractItems(from: page) ?? []).compactMap(parseSong)
    }

    public static func parseAlbums(from page: JSONNode) -> [ParsedAlbum] {
        (extractItems(from: page) ?? []).compactMap(parseAlbum)
    }

    public static func parseArtists(from page: JSONNode) -> [ParsedArtist] {
        (extractItems(from: page) ?? []).compactMap(parseArtist)
    }

    public static func parsePlaylists(from page: JSONNode) -> [ParsedPlaylist] {
        (extractItems(from: page) ?? []).compactMap(parsePlaylist)
    }

    public static func parsePodcasts(from page: JSONNode) -> [ParsedPodcast] {
        (extractItems(from: page) ?? []).compactMap(parsePodcast)
    }

    /// Community playlists off an artist page: shelf rows whose browse id is
    /// a plain playlist (no radio, mixes, or album links), capped at 10.
    public static func extractCommunityPlaylists(from page: JSONNode) -> [ParsedPlaylist] {
        let rows = (BrowseLens.browseSections(page) ?? []).lazy.flatMap { $0.at("musicShelfRenderer", "contents").elements }
        return Array(rows.filter { row in
            guard let id = row["musicResponsiveListItemRenderer"]?.browseId.map(normalizePlaylistId) else { return false }
            return !["RD", "OLAK", "MPREb_"].contains(where: id.hasPrefix)
        }.compactMap(parsePlaylist).prefix(10))
    }

    /// Strips the `VL` browse prefix down to the raw playlist id.
    public static func normalizePlaylistId(_ id: String) -> String {
        id.hasPrefix("VL") ? String(id.dropFirst(2)) : id
    }
}
