//
//  YouTubeMusicWatchParser.swift
//  SwiftyTube
//
//  Created by 686udjie on 30/11/2026.
//

import Foundation

/// Metadata of the song a `/player` response describes — `videoDetails` plus
/// the `playerMicroformatRenderer` counts/thumbnail.
public struct YouTubeMusicWatchInfo: Sendable, Hashable {
    public var title: String
    public var artistName: String?
    public var artistBrowseId: String?
    public var thumbnailUrl: String?
    public var durationSeconds: Int

    public init(
        title: String,
        artistName: String? = nil,
        artistBrowseId: String? = nil,
        thumbnailUrl: String? = nil,
        durationSeconds: Int = 0
    ) {
        self.title = title
        self.artistName = artistName
        self.artistBrowseId = artistBrowseId
        self.thumbnailUrl = thumbnailUrl
        self.durationSeconds = durationSeconds
    }
}

/// Parses song metadata out of a `/player` response (`videoDetails` +
/// `microformat`). The music `/next` response no longer ships the watch
/// header, so `/player` is the reliable source.
public enum YouTubeMusicWatchParser: Sendable {
    /// Song info from a player response, or nil when `videoDetails` is absent.
    public static func watch(in player: JSONNode) -> YouTubeMusicWatchInfo? {
        guard let details = player["videoDetails"], let title = details["title"]?.string, !title.isEmpty else { return nil }
        let microformat = player.at("microformat", "playerMicroformatRenderer")
        return YouTubeMusicWatchInfo(
            title: title,
            artistName: details["author"]?.string ?? microformat?["ownerChannelName"]?.string,
            artistBrowseId: details["channelId"]?.string,
            thumbnailUrl: details.thumbnailURL ?? microformat?.thumbnailURL,
            durationSeconds: details["lengthSeconds"]?.intOrText ?? 0
        )
    }
}
