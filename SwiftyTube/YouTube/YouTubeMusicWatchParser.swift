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
    public static func watch(in json: [String: Any]) -> YouTubeMusicWatchInfo? {
        guard let details = json["videoDetails"] as? [String: Any],
              let title = details["title"] as? String, !title.isEmpty else {
            return nil
        }
        let micro = InnerTubeDecode.dict(
            at: ["microformat", "playerMicroformatRenderer"], in: json
        )
        let thumbnails = (details["thumbnail"] as? [String: Any])?["thumbnails"]
            as? [[String: Any]]
            ?? (micro?["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
        return YouTubeMusicWatchInfo(
            title: title,
            artistName: (details["author"] as? String)
                ?? (micro?["ownerChannelName"] as? String),
            artistBrowseId: details["channelId"] as? String,
            thumbnailUrl: InnerTubeJSON.lastThumbnailURL(thumbnails),
            durationSeconds: (details["lengthSeconds"] as? String).flatMap(Int.init) ?? 0
        )
    }
}
