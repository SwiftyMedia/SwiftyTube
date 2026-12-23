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
    private static let shelfKeys: Set<String> = [
        "richShelfRenderer", "shelfRenderer", "horizontalCardListRenderer", "reelShelfRenderer"
    ]

    public static func page(in json: [String: Any]) -> YouTubeExplorePage {
        var shelves: [YouTubeExplorePage.Shelf] = []
        YouTubeFeedParser.walk(json["contents"] ?? [:]) { renderer, key in
            guard shelfKeys.contains(key), let shelf = shelf(from: renderer) else { return }
            shelves.append(shelf)
        }
        let tabs = YouTubeFeeds.channelTabs(in: json).filter(holdsVideos)
        let continuation = YouTubeFeedParser.continuation(in: json)
        guard shelves.count < 2 else {
            if continuation != nil { SwiftyTubeLog.notice("An explore page has more shelves than its first part shows") }
            return YouTubeExplorePage(tabs: tabs.count > 1 ? tabs : [], shelves: shelves)
        }
        // A lone shelf may share the page with a loose grid
        var list = contents(of: json)
        list.title = shelves.first?.title
        list.more = shelves.first?.more
        return YouTubeExplorePage(tabs: tabs.count > 1 ? tabs : [], list: list, continuation: continuation)
    }

    /// Music's Posts and a game's About have nothing to play
    private static func holdsVideos(_ tab: YouTubeChannelTab) -> Bool {
        tab.kind != .posts && tab.url?.hasSuffix("/about") != true
    }

    /// Nil for shelves of posts, and for untitled wrappers around a plain list
    private static func shelf(from renderer: [String: Any]) -> YouTubeExplorePage.Shelf? {
        let source = InnerTubeDecode.dict(at: ["header", "richListHeaderRenderer"], in: renderer) ?? renderer
        guard let title = InnerTubeDecode.runsTextTolerant(source["title"]), !title.isEmpty else { return nil }
        var shelf = contents(of: renderer)
        guard !shelf.isEmpty else { return nil }
        shelf.title = title
        let endpoint = InnerTubeDecode.dict(at: ["endpoint", "browseEndpoint"], in: source)
        shelf.more = (endpoint?["browseId"] as? String).map {
            YouTubeBrowseTarget(browseId: $0, params: endpoint?["params"] as? String)
        }
        return shelf
    }

    private static func contents(of json: [String: Any]) -> YouTubeExplorePage.Shelf {
        YouTubeExplorePage.Shelf(
            videos: videos(in: json),
            playlists: YouTubeFeedParser.playlists(in: json),
            channels: YouTubeFeedParser.channels(in: json),
            games: games(in: json)
        )
    }

    private static func videos(in json: [String: Any]) -> [YouTubeVideo] {
        let keys = YouTubeFeedParser.videoKeys.union(YouTubeFeedParser.lockupKeys).union(["videoCardRenderer"])
        return YouTubeFeedParser.collect(in: json, keys: keys) { renderer, key in
            switch key {
            case "lockupViewModel": YouTubeFeedParser.video(fromLockup: renderer)
            case "shortsLockupViewModel": YouTubeFeedParser.video(fromShortsLockup: renderer)
            case "videoCardRenderer": video(fromCard: renderer)
            default: YouTubeFeedParser.video(from: renderer, rendererKey: key)
            }
        }
    }

    /// The Gaming page's cards name the channel and counts under keys of their own
    private static func video(fromCard card: [String: Any]) -> YouTubeVideo? {
        guard var video = YouTubeFeedParser.video(from: card, rendererKey: "videoCardRenderer") else { return nil }
        let byline = YouTubeFeedParser.bylineInfo(["shortBylineText": card["bylineText"] ?? [:]])
        video.channelTitle = byline?.title
        video.channelId = byline?.channelId
        // "91M views · 2 months ago"
        let parts = InnerTubeDecode.runsTextTolerant(card["metadataText"])?.components(separatedBy: " · ") ?? []
        video.viewCountText = parts.first
        video.shortViewCountText = parts.first
        video.publishedTimeText = parts.count > 1 ? parts[1] : nil
        return video
    }

    private static func games(in json: [String: Any]) -> [YouTubeGame] {
        YouTubeFeedParser.collect(in: json, keys: ["gameDetailsRenderer"]) { game, _ in
            let endpoint = InnerTubeDecode.dict(at: ["endpoint", "browseEndpoint"], in: game)
            guard let title = InnerTubeDecode.runsTextTolerant(game["title"]), !title.isEmpty,
                  let browseId = endpoint?["browseId"] as? String else { return nil }
            return YouTubeGame(
                title: title,
                boxArtURL: InnerTubeDecode.thumbnailURLWithScheme(game["boxArt"]),
                viewersText: InnerTubeDecode.runsTextTolerant(game["liveViewersText"]),
                target: YouTubeBrowseTarget(browseId: browseId, params: endpoint?["params"] as? String)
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
        YouTubeExploreParser.page(in: try await browse(browseId: target.browseId, params: target.params))
    }

    /// The next part of a page's `list`
    func moreOfExplorePage(continuation: String) async throws -> YouTubeExplorePage {
        YouTubeExploreParser.page(in: try await browse(continuation: continuation))
    }
}
