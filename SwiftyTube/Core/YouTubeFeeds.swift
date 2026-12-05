//
//  YouTubeFeeds.swift
//  SwiftyTube
//
//  Created by 686udjie on 17/10/2026.
//

import Foundation

/// Main-YouTube browse ids and channel-tab helpers. Used with the `.youtube`
/// service host; YouTube Music browse ids live with the `Sync` module.
public enum YouTubeFeeds: Sendable {
    // MARK: - Top-level feeds (`browseId`)

    /// Home recommendations. A guest with no watch history gets no videos
    /// here, only a `feedNudgeRenderer` ("Try searching to get started"),
    /// whichever client asks; the `Topic` pages still answer signed out.
    public static let home = "FEwhat_to_watch"
    /// Trending. YouTube retired the Trending page in 2025 and now answers
    /// this id with "invalid argument"; the `Topic` pages are the nearest
    /// thing.
    public static let trending = "FEtrending"
    /// Subscription uploads (signed in).
    public static let subscriptions = "FEsubscriptions"
    /// Watch history (signed in).
    public static let history = "FEhistory"
    /// YouTube Music watch history (signed in, `.music` host).
    public static let musicHistory = "FEmusic_history"
    /// Shorts feed.
    public static let shorts = "FEshorts"

    // MARK: - Topic pages

    /// YouTube's own topic channels. Browse one like any channel id: its
    /// home tab is shelves of what's popular in that topic, and it answers
    /// signed out. `YouTubeFeedParser.videos(in:)` reads all of these.
    public enum Topic: Sendable {
        /// Hits, new and trending songs, live performances.
        public static let music = "UC-9-kyTW8ZkZNDHQJ6FgpwQ"
        /// Trending, live games, highlights.
        public static let sports = "UCEgdi0XIXXZ-qJOFPf4JSKw"
        /// Streams live now, recent and upcoming.
        public static let live = "UC4R8DWoMoI7CAwX8_LjQHig"
        /// Top stories and live news.
        public static let news = "UCYfdidRxbB8Qhf0Nx7ioOYw"
    }

    // MARK: - Library playlists

    /// Liked videos. Browse with `playlistBrowseId(likedVideosPlaylistId)`.
    public static let likedVideosPlaylistId = "LL"
    /// Watch later. Browse with `playlistBrowseId(watchLaterPlaylistId)`.
    public static let watchLaterPlaylistId = "WL"

    /// Playlist `browseId` (`VL` + id); accepts an already-prefixed id.
    public static func playlistBrowseId(_ playlistId: String) -> String {
        playlistId.hasPrefix("VL") ? playlistId : "VL\(playlistId)"
    }

    // MARK: - Channel tabs

    /// Parse the tab chips off a channel browse response. Reusing these
    /// `params` is safer than hardcoding tab protobufs that YouTube rotates.
    public static func channelTabs(in json: [String: Any]) -> [YouTubeChannelTab] {
        tabRenderers(in: json).compactMap { tab in
            guard let title = tabTitle(tab) else { return nil }
            let endpoint = tab["endpoint"] as? [String: Any]
            let browse = endpoint?["browseEndpoint"] as? [String: Any]
            return YouTubeChannelTab(
                title: title,
                params: browse?["params"] as? String,
                browseId: browse?["browseId"] as? String,
                selected: tab["selected"] as? Bool ?? false,
                url: InnerTubeDecode.string(at: ["commandMetadata", "webCommandMetadata", "url"], in: endpoint ?? [:])
            )
        }
    }

    static func tabRenderers(in json: [String: Any]) -> [[String: Any]] {
        guard let contents = json["contents"] as? [String: Any] else { return [] }
        let tabArrays = [
            (contents["twoColumnBrowseResultsRenderer"] as? [String: Any])?["tabs"],
            (contents["singleColumnBrowseResultsRenderer"] as? [String: Any])?["tabs"]
        ]
        for case let tabs as [[String: Any]] in tabArrays {
            let renderers = tabs.compactMap { $0["tabRenderer"] as? [String: Any] }
            if !renderers.isEmpty { return renderers }
        }
        return []
    }

    static func tabTitle(_ tab: [String: Any]) -> String? {
        if let title = tab["title"] as? String, !title.isEmpty { return title }
        return InnerTubeJSON.runsText(tab["title"] as? [String: Any])
    }
}

/// A chip on a channel page (Videos / Shorts / Live / Playlists / ...).
public struct YouTubeChannelTab: Sendable, Hashable, Codable {
    public let title: String
    public let params: String?
    public let browseId: String?
    public let selected: Bool
    /// The tab's web path, like "/@handle/videos".
    public let url: String?

    /// Which tab this is. Titles follow the account's language; the last
    /// part of the web path doesn't.
    public enum Kind: String, Sendable, CaseIterable {
        case home = "featured"
        case videos
        case shorts
        case live = "streams"
        case releases
        case podcasts
        case playlists
        case posts
        case other
    }

    public var kind: Kind {
        guard let last = url?.split(separator: "/").last else { return .other }
        return Kind(rawValue: String(last)) ?? .other
    }

    public init(
        title: String,
        params: String? = nil,
        browseId: String? = nil,
        selected: Bool = false,
        url: String? = nil
    ) {
        self.title = title
        self.params = params
        self.browseId = browseId
        self.selected = selected
        self.url = url
    }
}
