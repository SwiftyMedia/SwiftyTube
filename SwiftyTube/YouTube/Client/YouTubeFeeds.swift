//
//  YouTubeFeeds.swift
//  SwiftyTube
//
//  Created by 686udjie on 17/10/2026.
//

import Foundation

/// Main-YouTube browse ids and channel-tab helpers. Used with the `.youtube`
/// service host; YouTube Music browse ids live under `Music/`.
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
    /// Every channel you subscribe to (signed in); rows parse with `YouTubeFeedParser.channels(in:)`
    public static let subscribedChannels = "FEchannels"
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
        /// Featured games, trending gaming videos and Shorts.
        public static let gaming = "UCOpNcN46UbXVtpKMrmU4Abg"
        /// Playlists and courses from educators.
        public static let learning = "UCtFRv9O2AHqOZjjynzrv-xg"
        public static let fashion = "UCrpQ4p1Ql_hG8rKXIKM1MOQ"
        /// Popular episodes and shows. Answers 400 without `podcastsParams`.
        public static let podcasts = "FEpodcasts_destination"
        public static let podcastsParams = "qgcCCAE%3D"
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

    /// The playlist's own id, from either form
    public static func playlistId(_ browseId: String) -> String {
        browseId.hasPrefix("VL") ? String(browseId.dropFirst(2)) : browseId
    }

    // MARK: - Channel tabs

    /// Parse the tab chips off a channel browse response. Reusing these
    /// `params` is safer than hardcoding tab protobufs that YouTube rotates.
    public static func channelTabs(in page: JSONNode) -> [YouTubeChannelTab] {
        for tabs in tabLists(in: page) {
            let rows = tabs.elements.compactMap { $0["tabRenderer"] }
            if !rows.isEmpty { return rows.compactMap(channelTab) }
        }
        return []
    }

    private static func channelTab(_ tab: JSONNode) -> YouTubeChannelTab? {
        guard let title = tab["title"]?.text, !title.isEmpty else { return nil }
        let endpoint = tab["endpoint"], browse = endpoint?["browseEndpoint"]
        return YouTubeChannelTab(
            title: title,
            params: browse?["params"]?.string,
            browseId: browse?["browseId"]?.string,
            selected: tab["selected"]?.bool ?? false,
            url: endpoint?.at("commandMetadata", "webCommandMetadata", "url")?.string
        )
    }

    /// The `params` of a channel's Search tab for `browse(browseId:params:query:)`; nil if it has none
    public static func channelSearchParams(in page: JSONNode) -> String? {
        for tab in tabLists(in: page).flatMap(\.elements) {
            if let params = tab.at("expandableTabRenderer", "endpoint", "browseEndpoint", "params")?.string { return params }
        }
        return nil
    }

    /// A channel page's `tabs` arrays: the two-column (web) layout's, then the single-column one's
    private static func tabLists(in page: JSONNode) -> [JSONNode] {
        [
            page.at("contents", "twoColumnBrowseResultsRenderer", "tabs"),
            page.at("contents", "singleColumnBrowseResultsRenderer", "tabs")
        ].compactMap { $0 }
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
