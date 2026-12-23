//
//  YouTubeFeedParser.swift
//  SwiftyTube
//
//  Created by 686udjie on 17/10/2026.
//

import Foundation

/// Tolerant parsers for browse / search responses. Renderers move around
/// between layouts, so rows are collected by sweeping the whole page and
/// deduped by id rather than by fixed paths.
public enum YouTubeFeedParser: Sendable {
    /// Renderers that carry a video. `video(in:name:)` picks a reader by position, so new names go at the end
    static let videoNames: [StaticString] = [
        "lockupViewModel", "shortsLockupViewModel", "reelItemRenderer", "videoRenderer", "compactVideoRenderer",
        "gridVideoRenderer", "videoWithContextRenderer", "playlistVideoRenderer", "playlistPanelVideoRenderer",
        "gridPlaylistVideoRenderer"
    ]

    // MARK: - Collections

    /// Every video in the response, in document order, deduped by id.
    public static func videos(in page: JSONNode) -> [YouTubeVideo] {
        collect(in: page, videoNames, video(in:name:))
    }

    /// Every channel in the response, deduped by id/handle/title.
    public static func channels(in page: JSONNode) -> [YouTubeChannel] {
        collect(in: page, ["channelRenderer", "gridChannelRenderer"]) { row, _ in channel(from: row) }
    }

    /// Every playlist in the response, deduped by id.
    public static func playlists(in page: JSONNode) -> [YouTubePlaylist] {
        collect(in: page, ["lockupViewModel", "playlistRenderer", "gridPlaylistRenderer", "compactPlaylistRenderer"]) { row, name in
            name == 0 ? playlist(fromLockup: row) : playlist(from: row)
        }
    }

    /// Titled carousels (home / channel shelves).
    public static func shelves(in page: JSONNode) -> [YouTubeShelf] {
        var out: [YouTubeShelf] = []
        page.forEach(["shelfRenderer", "richShelfRenderer"]) { row, _ in
            let shelf = YouTubeShelf(
                title: row["title"]?.text,
                subtitle: row["subtitle"]?.text ?? row["subtitleText"]?.text,
                videos: videos(in: row),
                playlists: playlists(in: row)
            )
            if !shelf.videos.isEmpty || !shelf.playlists.isEmpty { out.append(shelf) }
            return true
        }
        return out
    }

    /// Search page across all renderer types.
    public static func searchResults(in page: JSONNode) -> YouTubeSearchResults {
        let videos = videos(in: page)
        let channels = channels(in: page)
        let playlists = playlists(in: page)
        let correction = searchCorrection(in: page)
        var items = searchItems(in: page)
        if items.isEmpty {
            // A layout without item sections: keep everything, channels first.
            items = channels.map(YouTubeSearchItem.channel)
                + playlists.map(YouTubeSearchItem.playlist)
                + videos.map(YouTubeSearchItem.video)
        }
        return YouTubeSearchResults(
            videos: videos,
            channels: channels,
            playlists: playlists,
            estimatedResults: page["estimatedResults"]?.intOrText,
            continuation: continuation(in: page),
            correctedQuery: correction.map(correctedQuery),
            items: items,
            correction: correction
        )
    }

    /// The alternate query YouTube suggests when it corrects a search —
    /// `didYouMeanRenderer`'s corrected text, else the "search instead for"
    /// query of `showingResultsForRenderer`.
    private static func correctedQuery(_ correction: YouTubeSearchCorrection) -> String {
        switch correction.kind {
        case .didYouMean: correction.correctedQuery
        case .showingResultsFor: correction.originalQuery ?? correction.correctedQuery
        }
    }

    /// Shorts reel sequence page (`reel/reel_watch_sequence`): ids live under
    /// `entries[].command.reelWatchEndpoint.videoId`, the next-page token at
    /// the root `continuationEndpoint`. Each entry also embeds a full
    /// `playerResponse` (`unserializedPrefetchData`) — title, channel, counts
    /// and thumbnail come from it for free.
    public static func shortsSequence(in page: JSONNode) -> YouTubeShortsPage {
        var ids: [String] = [], videos: [YouTubeVideo] = []
        var seen = Set<String>()
        for entry in page["entries"].elements {
            let endpoint = entry.at("command", "reelWatchEndpoint")
            guard let id = endpoint?["videoId"]?.string, seen.insert(id).inserted else { continue }
            ids.append(id)
            if let player = endpoint?.at("unserializedPrefetchData", "playerResponse"), let video = shortVideo(from: player, videoId: id) {
                videos.append(video)
            }
        }
        return YouTubeShortsPage(
            videoIds: ids, videos: videos,
            continuation: page.at("continuationEndpoint", "continuationCommand", "token")?.string
        )
    }

    /// `YouTubeVideo` from an entry's embedded `playerResponse`.
    private static func shortVideo(from player: JSONNode, videoId: String) -> YouTubeVideo? {
        guard let details = player["videoDetails"], let title = details["title"]?.string, !title.isEmpty else { return nil }
        let micro = player.at("microformat", "playerMicroformatRenderer")
        return YouTubeVideo(
            videoId: videoId,
            title: title,
            channelTitle: details["author"]?.string,
            channelId: details["channelId"]?.string,
            durationSeconds: details["lengthSeconds"]?.string.flatMap { Int($0) },
            thumbnailURL: details["thumbnail"]?.thumbnailURL,
            viewCountText: micro?["viewCount"]?.intOrText.map { $0.formattedViews() },
            likeCountText: micro?["likeCount"]?.intOrText.map { $0.formatted() },
            isShort: true
        )
    }

    // MARK: - Continuation

    /// Next-page token: `continuationCommand.token`, else `nextContinuationData`.
    public static func continuation(in page: JSONNode) -> String? {
        // The page's own list comes first: a channel header nests an About
        // panel with a continuation of its own.
        for list in [page["contents"], page["onResponseReceivedActions"], page["onResponseReceivedEndpoints"],
                     page["onResponseReceivedCommands"], page["continuationContents"], page] {
            if let token = list.flatMap(firstContinuation) { return token }
        }
        return nil
    }

    private static func firstContinuation(in node: JSONNode) -> String? {
        var token: String?
        node.forEach(["continuationItemRenderer", "continuationItemViewModel", "nextContinuationData", "reloadContinuationData"]) { item, name in
            token = switch name {
            case 0: item.at("continuationEndpoint", "continuationCommand", "token")?.string
            // Newer playlist pages (lockupViewModel rows) end with this.
            case 1: item.at("continuationCommand", "innertubeCommand", "continuationCommand", "token")?.string
            default: item["continuation"]?.string
            }
            return token == nil
        }
        return token
    }

    // MARK: - Renderer → model

    /// - Parameter name: The row's place in `videoNames`
    static func video(in row: JSONNode, name: Int) -> YouTubeVideo? {
        switch name {
        case 0: video(fromLockup: row)
        case 1: video(fromShortsLockup: row)
        default: video(from: row, isReel: name == 2)
        }
    }

    static func video(from row: JSONNode, isReel: Bool = false) -> YouTubeVideo? {
        guard let videoId = row["videoId"]?.string, !videoId.isEmpty else { return nil }
        let byline = bylineInfo(row)
        let lengthText = row["lengthText"]?.text?.trimmingCharacters(in: .whitespacesAndNewlines)
        let isLive = lengthText?.uppercased() == "LIVE" || hasLiveBadge(row)
        let avatars = row.at("avatar", "decoratedAvatarViewModel", "avatar", "avatarViewModel", "image", "sources")
            ?? row.at("channelThumbnailSupportedRenderers", "channelThumbnailWithLinkRenderer", "thumbnail", "thumbnails")
            ?? row.at("channelThumbnail", "thumbnails")
        let views = row["viewCountText"]?.text, shortViews = row["shortViewCountText"]?.text
        return YouTubeVideo(
            videoId: videoId,
            title: row["title"]?.text ?? row["headline"]?.text ?? "",
            channelTitle: byline?.title,
            channelId: byline?.channelId,
            durationSeconds: isLive ? nil : lengthText.flatMap(DurationFormat.parseClock),
            thumbnailURL: row.thumbnailURL,
            channelAvatarURL: avatars.elements.last?["url"]?.string ?? avatarURL(in: row),
            viewCountText: views ?? shortViews,
            shortViewCountText: shortViews ?? views,
            publishedTimeText: row["publishedTimeText"]?.text,
            isLive: isLive,
            isShort: isReel || row.at("navigationEndpoint", "reelWatchEndpoint")?.isObject == true,
            notInterested: notInterested(inMenu: row["menu"]),
            watchedPercent: watchedPercent(in: row),
            dontRecommendChannel: dontRecommendChannel(inMenu: row["menu"]),
            scheduledStart: row.at("upcomingEventData", "startTime")?.intOrText.map { Date(timeIntervalSince1970: TimeInterval($0)) }
        )
    }

    /// YouTube's red bar: `percentDurationWatched` on older rows, `startPercent` on lockups
    static func watchedPercent(in row: JSONNode) -> Int? {
        var percent: Int?
        row.forEach(["thumbnailOverlayResumePlaybackRenderer", "thumbnailOverlayProgressBarViewModel"]) { bar, name in
            percent = bar[name == 0 ? "percentDurationWatched" : "startPercent"]?.intOrText
            return percent == nil
        }
        return percent
    }

    static func channel(from row: JSONNode) -> YouTubeChannel? {
        guard let title = row["title"]?.text, !title.isEmpty else { return nil }
        var subscribers = row["subscriberCountText"]?.text
        var videoCount = row["videoCountText"]?.text ?? row["videosCountText"]?.text
        var handle: String?
        // Search results shift the fields: the handle sits in
        // `subscriberCountText` and the subscriber count in `videoCountText`.
        if let text = subscribers, text.hasPrefix("@") {
            handle = String(text.dropFirst())
            subscribers = videoCount
            videoCount = nil
        }
        let link = row.at("navigationEndpoint", "browseEndpoint")
        return YouTubeChannel(
            channelId: row["channelId"]?.string ?? link?["browseId"]?.string,
            title: title,
            handle: handle ?? link?["canonicalBaseUrl"]?.string.map { $0.hasPrefix("/@") ? String($0.dropFirst(2)) : $0 },
            thumbnailURL: row.thumbnailURLWithScheme,
            subscriberCountText: subscribers,
            videoCountText: videoCount,
            description: row["descriptionSnippet"]?.text
        )
    }

    static func playlist(from row: JSONNode) -> YouTubePlaylist? {
        guard let playlistId = row["playlistId"]?.string, !playlistId.isEmpty else { return nil }
        let byline = bylineInfo(row)
        let count = row["videoCount"]
        return YouTubePlaylist(
            playlistId: playlistId,
            title: row["title"]?.text ?? "",
            // `playlistRenderer` nests its images: thumbnails[0].thumbnails.
            thumbnailURL: row.thumbnailURL ?? row["thumbnails"].elements.first?.thumbnailURL,
            videoCountText: row["videoCountText"]?.text ?? count?.string ?? count?.int.map { "\($0) videos" },
            channelTitle: byline?.title,
            channelId: byline?.channelId
        )
    }

    // MARK: - Shared helpers

    /// (channel name, channel id) from any byline shape.
    static func bylineInfo(_ row: JSONNode) -> (title: String, channelId: String?)? {
        byline(row["ownerText"]) ?? byline(row["longBylineText"]) ?? byline(row["shortBylineText"])
    }

    static func byline(_ text: JSONNode?) -> (title: String, channelId: String?)? {
        var title = "", channelId: String?
        for run in (text?["runs"]).elements {
            title += run["text"]?.string ?? ""
            channelId = channelId ?? run.at("navigationEndpoint", "browseEndpoint", "browseId")?.string
        }
        return title.isEmpty ? nil : (title, channelId)
    }

    private static func hasLiveBadge(_ row: JSONNode) -> Bool {
        for badge in row["badges"].elements
        where badge.at("metadataBadgeRenderer", "label")?.string?.uppercased() == "LIVE" { return true }
        for overlay in row["thumbnailOverlays"].elements
        where overlay.at("thumbnailOverlayTimeStatusRenderer", "text")?.text?.uppercased() == "LIVE" { return true }
        return false
    }

    /// The `setVideoId` of `videoId` inside a playlist page
    /// (`VL…` browse response). `browse/edit_playlist` removal actions need
    /// this per-entry id, which the `YouTubeVideo` model doesn't carry.
    public static func setVideoId(forVideoId videoId: String, in page: JSONNode) -> String? {
        var result: String?
        page.forEach(["playlistVideoRenderer", "playlistPanelVideoRenderer"]) { row, _ in
            if row["videoId"]?.string == videoId, let id = row["setVideoId"]?.string, !id.isEmpty { result = id }
            return result == nil
        }
        return result
    }

    /// Sweep for `names`, deduping by the model's identity.
    static func collect<T: YouTubeIdentifiable>(
        in page: JSONNode,
        _ names: [StaticString],
        _ read: (JSONNode, Int) -> T?
    ) -> [T] {
        var seen = Set<String>()
        var out: [T] = []
        page.forEach(names) { row, name in
            if let model = read(row, name), seen.insert(model.swiftyTubeIdentity).inserted { out.append(model) }
            return true
        }
        return out
    }
}

/// Common identity for dedupe.
protocol YouTubeIdentifiable {
    var swiftyTubeIdentity: String { get }
}

extension YouTubeVideo: YouTubeIdentifiable {
    var swiftyTubeIdentity: String { videoId }
}

extension YouTubePlaylist: YouTubeIdentifiable {
    var swiftyTubeIdentity: String { playlistId }
}

extension YouTubeChannel: YouTubeIdentifiable {
    var swiftyTubeIdentity: String { channelId ?? handle ?? title }
}
