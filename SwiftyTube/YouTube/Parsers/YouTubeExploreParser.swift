//
//  YouTubeExploreParser.swift
//  SwiftyTube
//
//  Created by 686udjie on 21/12/2026.
//

import Foundation

/// A page to `browse`, such as a topic or a shelf's full list
public struct YouTubeBrowseTarget: Sendable, Hashable, Codable {
    public var browseId: String
    public var params: String?

    public init(browseId: String, params: String? = nil) {
        self.browseId = browseId
        self.params = params
    }
}

/// A game on the Gaming page
public struct YouTubeGame: Sendable, Hashable {
    public var title: String
    /// Portrait cover
    public var boxArtURL: String?
    /// "50K watching worldwide"
    public var viewersText: String?
    /// Its live streams
    public var target: YouTubeBrowseTarget

    public init(title: String, boxArtURL: String? = nil, viewersText: String? = nil, target: YouTubeBrowseTarget) {
        self.title = title
        self.boxArtURL = boxArtURL
        self.viewersText = viewersText
        self.target = target
    }
}

/// One of YouTube's topic pages (`YouTubeFeeds.Topic`), or a shelf's full list
public struct YouTubeExplorePage: Sendable, Hashable {
    /// A shelf holds one kind of thing, so most of these are empty
    public struct Shelf: Sendable, Hashable {
        public var title: String?
        public var videos: [YouTubeVideo]
        /// Playlists, podcasts and YouTube Music's mixes
        public var playlists: [YouTubePlaylist]
        public var channels: [YouTubeChannel]
        public var games: [YouTubeGame]
        /// The title's link; nil when there's nothing more to show
        public var more: YouTubeBrowseTarget?

        public init(
            title: String? = nil,
            videos: [YouTubeVideo] = [],
            playlists: [YouTubePlaylist] = [],
            channels: [YouTubeChannel] = [],
            games: [YouTubeGame] = [],
            more: YouTubeBrowseTarget? = nil
        ) {
            self.title = title
            self.videos = videos
            self.playlists = playlists
            self.channels = channels
            self.games = games
            self.more = more
        }

        public var isEmpty: Bool {
            videos.isEmpty && playlists.isEmpty && channels.isEmpty && games.isEmpty
        }
    }

    /// Sub-pages such as News' "Business"; empty when there's only one
    public var tabs: [YouTubeChannelTab]
    public var shelves: [Shelf]
    /// What a page without shelves lists, or one with a single shelf, whose title it takes; nil when there are `shelves`
    public var list: Shelf?
    /// More of `list`, for `moreOfExplorePage(continuation:)`
    public var continuation: String?

    public init(
        tabs: [YouTubeChannelTab] = [],
        shelves: [Shelf] = [],
        list: Shelf? = nil,
        continuation: String? = nil
    ) {
        self.tabs = tabs
        self.shelves = shelves
        self.list = list
        self.continuation = continuation
    }
}

/// Topic pages mix the layouts of channels, Home and older pages
public enum YouTubeExploreParser: Sendable {
    public static func page(in page: JSONNode) -> YouTubeExplorePage {
        var shelves: [YouTubeExplorePage.Shelf] = []
        page["contents"]?.forEach([
            "richShelfRenderer", "shelfRenderer", "horizontalCardListRenderer", "reelShelfRenderer"
        ]) { row, _ in
            if let shelf = shelf(from: row) { shelves.append(shelf) }
            return true
        }
        let tabs = YouTubeFeeds.channelTabs(in: page).filter(holdsVideos)
        let continuation = YouTubeFeedParser.continuation(in: page)
        guard shelves.count < 2 else {
            if continuation != nil { SwiftyTubeLog.notice("An explore page has more shelves than its first part shows") }
            return YouTubeExplorePage(tabs: tabs.count > 1 ? tabs : [], shelves: shelves)
        }
        // A lone shelf may share the page with a loose grid
        var list = contents(of: page)
        list.title = shelves.first?.title
        list.more = shelves.first?.more
        return YouTubeExplorePage(tabs: tabs.count > 1 ? tabs : [], list: list, continuation: continuation)
    }

    /// Music's Posts and a game's About have nothing to play
    private static func holdsVideos(_ tab: YouTubeChannelTab) -> Bool {
        tab.kind != .posts && tab.url?.hasSuffix("/about") != true
    }

    /// Nil for shelves of posts, and for untitled wrappers around a plain list
    private static func shelf(from row: JSONNode) -> YouTubeExplorePage.Shelf? {
        let source = row.at("header", "richListHeaderRenderer") ?? row
        guard let title = source["title"]?.text, !title.isEmpty else { return nil }
        var shelf = contents(of: row)
        guard !shelf.isEmpty else { return nil }
        shelf.title = title
        shelf.more = browseTarget(source)
        return shelf
    }

    private static func browseTarget(_ row: JSONNode) -> YouTubeBrowseTarget? {
        let endpoint = row.at("endpoint", "browseEndpoint")
        return endpoint?["browseId"]?.string.map { YouTubeBrowseTarget(browseId: $0, params: endpoint?["params"]?.string) }
    }

    private static func contents(of node: JSONNode) -> YouTubeExplorePage.Shelf {
        YouTubeExplorePage.Shelf(
            videos: videos(in: node),
            playlists: YouTubeFeedParser.playlists(in: node),
            channels: YouTubeFeedParser.channels(in: node),
            games: games(in: node)
        )
    }

    private static func videos(in node: JSONNode) -> [YouTubeVideo] {
        let names = YouTubeFeedParser.videoNames
        return YouTubeFeedParser.collect(in: node, names + ["videoCardRenderer"]) { row, name in
            name == names.count ? video(fromCard: row) : YouTubeFeedParser.video(in: row, name: name)
        }
    }

    /// The Gaming page's cards name the channel and counts under keys of their own
    private static func video(fromCard card: JSONNode) -> YouTubeVideo? {
        guard var video = YouTubeFeedParser.video(from: card) else { return nil }
        let byline = YouTubeFeedParser.byline(card["bylineText"])
        video.channelTitle = byline?.title
        video.channelId = byline?.channelId
        // "91M views · 2 months ago"
        let parts = card["metadataText"]?.text?.components(separatedBy: " · ") ?? []
        video.viewCountText = parts.first
        video.shortViewCountText = parts.first
        video.publishedTimeText = parts.count > 1 ? parts[1] : nil
        return video
    }

    private static func games(in node: JSONNode) -> [YouTubeGame] {
        YouTubeFeedParser.collect(in: node, ["gameDetailsRenderer"]) { game, _ in
            guard let title = game["title"]?.text, !title.isEmpty, let target = browseTarget(game) else { return nil }
            return YouTubeGame(
                title: title,
                boxArtURL: game["boxArt"]?.thumbnailURLWithScheme,
                viewersText: game["liveViewersText"]?.text,
                target: target
            )
        }
    }
}

extension YouTubeGame: YouTubeIdentifiable {
    var swiftyTubeIdentity: String { target.browseId }
}

public extension InnerTubeClient {
    /// One of YouTube's topic pages, or a shelf's full list. The pages answer signed out
    func explorePage(_ target: YouTubeBrowseTarget) async throws -> YouTubeExplorePage {
        YouTubeExploreParser.page(in: try await browseNode(browseId: target.browseId, params: target.params))
    }

    /// The next part of a page's `list`
    func moreOfExplorePage(continuation: String) async throws -> YouTubeExplorePage {
        YouTubeExploreParser.page(in: try await browseNode(continuation: continuation))
    }
}
