//
//  YouTubePlaylistPanelParser.swift
//  SwiftyTube
//
//  Created by 686udjie on 12/12/2026.
//

import Foundation

/// A playlist as the watch page's panel lists it, from `next`; the only way to read a mix, which `browse` calls unviewable
public struct YouTubePlaylistPanel: Sendable {
    public var playlistId: String
    /// "Mix - Rick Astley - Never Gonna Give You Up"
    public var title: String
    public var videos: [YouTubeVideo]
    /// Where the requested video sits in `videos`
    public var currentIndex: Int
    /// A mix: YouTube keeps adding to it, so ask `next` again from the last video for more
    public var isInfinite: Bool
}

public enum YouTubePlaylistPanelParser {
    /// The panel in a `next` response sent a `playlistId`; nil when the video isn't playing from one
    public static func panel(in json: [String: Any]) -> YouTubePlaylistPanel? {
        guard let panel = InnerTubeDecode.dict(
            at: ["contents", "twoColumnWatchNextResults", "playlist", "playlist"], in: json
        ), let playlistId = panel["playlistId"] as? String else { return nil }
        let videos = YouTubeFeedParser.videos(in: ["contents": panel["contents"] ?? []])
        return YouTubePlaylistPanel(
            playlistId: playlistId,
            title: panel["title"] as? String ?? InnerTubeDecode.runsTextTolerant(panel["titleText"]) ?? "",
            videos: videos,
            currentIndex: min(max(panel["currentIndex"] as? Int ?? 0, 0), max(videos.count - 1, 0)),
            isInfinite: panel["isInfinite"] as? Bool ?? false
        )
    }
}

public extension YouTubeFeeds {
    /// A mix (`RD…`): played through `next` and `YouTubePlaylistPanelParser`, since `browse` won't list it
    static func isMix(_ playlistId: String) -> Bool {
        let id = playlistId.hasPrefix("VL") ? String(playlistId.dropFirst(2)) : playlistId
        return id.hasPrefix("RD")
    }
}
