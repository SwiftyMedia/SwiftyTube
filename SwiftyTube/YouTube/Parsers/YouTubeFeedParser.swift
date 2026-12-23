//
//  YouTubeFeedParser.swift
//  SwiftyTube
//
//  Created by 686udjie on 17/10/2026.
//

import Foundation

/// Tolerant parsers for browse / search responses. Renderers move around
/// between layouts, so rows are collected by a recursive sweep and deduped by
/// id rather than by fixed paths.
public enum YouTubeFeedParser: Sendable {
    /// Renderer keys that carry a video.
    static let videoKeys: Set<String> = [
        "videoRenderer",
        "compactVideoRenderer",
        "gridVideoRenderer",
        "videoWithContextRenderer",
        "reelItemRenderer",
        "playlistVideoRenderer",
        "playlistPanelVideoRenderer",
        "gridPlaylistVideoRenderer",
        "reelItemRenderer"
    ]

    /// Newer content shapes (video or playlist depending on `contentType`).
    static let lockupKeys: Set<String> = ["lockupViewModel", "shortsLockupViewModel"]

    // MARK: - Collections

    /// Every video in the response, in document order, deduped by id.
    public static func videos(in json: [String: Any]) -> [YouTubeVideo] {
        collect(in: json, keys: videoKeys.union(lockupKeys)) { renderer, key in
            switch key {
            case "lockupViewModel":
                return video(fromLockup: renderer)
            case "shortsLockupViewModel":
                return video(fromShortsLockup: renderer)
            default:
                return video(from: renderer, rendererKey: key)
            }
        }
    }

    /// Every channel in the response, deduped by id/handle/title.
    public static func channels(in json: [String: Any]) -> [YouTubeChannel] {
        collect(in: json, keys: ["channelRenderer", "gridChannelRenderer"]) { renderer, _ in
            channel(from: renderer)
        }
    }

    /// Every playlist in the response, deduped by id.
    public static func playlists(in json: [String: Any]) -> [YouTubePlaylist] {
        let keys = lockupKeys.union(["playlistRenderer", "gridPlaylistRenderer", "compactPlaylistRenderer"])
        return collect(in: json, keys: keys) { renderer, key in
            key == "lockupViewModel" ? playlist(fromLockup: renderer) : playlist(from: renderer)
        }
    }

    /// Titled carousels (home / channel shelves).
    public static func shelves(in json: [String: Any]) -> [YouTubeShelf] {
        var out: [YouTubeShelf] = []
        walk(json) { renderer, key in
            guard key == "shelfRenderer" || key == "richShelfRenderer" else { return }
            let shelf = YouTubeShelf(
                title: InnerTubeDecode.runsTextTolerant(renderer["title"]),
                subtitle: InnerTubeDecode.runsTextTolerant(renderer["subtitle"])
                    ?? InnerTubeDecode.runsTextTolerant(renderer["subtitleText"]),
                videos: videos(in: renderer),
                playlists: playlists(in: renderer)
            )
            if !shelf.videos.isEmpty || !shelf.playlists.isEmpty {
                out.append(shelf)
            }
        }
        return out
    }

    /// Search page across all renderer types.
    public static func searchResults(in json: [String: Any]) -> YouTubeSearchResults {
        let videos = videos(in: json)
        let channels = channels(in: json)
        let playlists = playlists(in: json)
        var items = searchItems(in: json)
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
            estimatedResults: InnerTubeDecode.intFromStringOrInt(json["estimatedResults"]),
            continuation: continuation(in: json),
            correctedQuery: correctedQuery(in: json),
            items: items,
            correction: searchCorrection(in: json)
        )
    }

    /// The alternate query YouTube suggests when it corrects a search —
    /// `didYouMeanRenderer`'s corrected text, else the "search instead for"
    /// query of `showingResultsForRenderer`.
    static func correctedQuery(in json: [String: Any]) -> String? {
        guard let correction = searchCorrection(in: json) else { return nil }
        switch correction.kind {
        case .didYouMean: return correction.correctedQuery
        case .showingResultsFor: return correction.originalQuery ?? correction.correctedQuery
        }
    }

    /// Shorts reel sequence page (`reel/reel_watch_sequence`): ids live under
    /// `entries[].command.reelWatchEndpoint.videoId`, the next-page token at
    /// the root `continuationEndpoint`. Each entry also embeds a full
    /// `playerResponse` (`unserializedPrefetchData`) — title, channel, counts
    /// and thumbnail come from it for free.
    public static func shortsSequence(in json: [String: Any]) -> YouTubeShortsPage {
        var ids: [String] = []
        var videos: [YouTubeVideo] = []
        var seen = Set<String>()
        if let entries = json["entries"] as? [[String: Any]] {
            for entry in entries {
                guard let id = InnerTubeDecode.string(
                    at: ["command", "reelWatchEndpoint", "videoId"], in: entry
                ), seen.insert(id).inserted else { continue }
                ids.append(id)
                if let video = shortVideo(fromEntry: entry, videoId: id) {
                    videos.append(video)
                }
            }
        }
        let continuation = InnerTubeDecode.string(
            at: ["continuationEndpoint", "continuationCommand", "token"], in: json
        )
        return YouTubeShortsPage(videoIds: ids, videos: videos, continuation: continuation)
    }

    /// `YouTubeVideo` from an entry's embedded `playerResponse`.
    static func shortVideo(fromEntry entry: [String: Any], videoId: String) -> YouTubeVideo? {
        guard let player = InnerTubeDecode.dict(
            at: ["command", "reelWatchEndpoint", "unserializedPrefetchData", "playerResponse"],
            in: entry
        ), let details = player["videoDetails"] as? [String: Any] else { return nil }

        let micro = InnerTubeDecode.dict(
            at: ["microformat", "playerMicroformatRenderer"], in: player
        )
        let viewCount = micro.flatMap {
            InnerTubeDecode.intFromStringOrInt($0["viewCount"])
        }
        let likeCount = micro.flatMap {
            InnerTubeDecode.intFromStringOrInt($0["likeCount"])
        }
        let title = (details["title"] as? String) ?? ""
        guard !title.isEmpty else { return nil }

        return YouTubeVideo(
            videoId: videoId,
            title: title,
            channelTitle: details["author"] as? String,
            channelId: details["channelId"] as? String,
            durationSeconds: (details["lengthSeconds"] as? String).flatMap(Int.init),
            thumbnailURL: InnerTubeDecode.thumbnailURLTolerant(
                details["thumbnail"] as? [String: Any]
            ),
            viewCountText: viewCount.map { $0.formattedViews() },
            likeCountText: likeCount.map { $0.formatted() },
            isShort: true
        )
    }

    // MARK: - Continuation

    /// Next-page token: `continuationCommand.token`, else `nextContinuationData`.
    public static func continuation(in json: [String: Any]) -> String? {
        // The page's own list comes first. A channel header nests an About
        // panel with a continuation of its own, and a walk over the whole
        // response reached either one first depending on dictionary order.
        let listKeys = [
            "contents", "onResponseReceivedActions", "onResponseReceivedEndpoints",
            "onResponseReceivedCommands", "continuationContents"
        ]
        for key in listKeys {
            if let value = json[key], let token = firstContinuation(in: value) {
                return token
            }
        }
        return firstContinuation(in: json)
    }

    private static func firstContinuation(in value: Any) -> String? {
        var token: String?
        walk(value) { renderer, key in
            guard token == nil else { return }
            switch key {
            case "continuationItemRenderer":
                token = InnerTubeDecode.string(
                    at: ["continuationEndpoint", "continuationCommand", "token"], in: renderer
                )
            case "continuationItemViewModel":
                // Newer playlist pages (lockupViewModel rows) end with this.
                token = InnerTubeDecode.string(
                    at: ["continuationCommand", "innertubeCommand", "continuationCommand", "token"], in: renderer
                )
            case "nextContinuationData", "reloadContinuationData":
                token = renderer["continuation"] as? String
            default:
                break
            }
        }
        return token
    }

    // MARK: - Renderer → model

    static func video(from renderer: [String: Any], rendererKey: String) -> YouTubeVideo? {
        guard let videoId = renderer["videoId"] as? String, !videoId.isEmpty else { return nil }
        let title = InnerTubeDecode.runsTextTolerant(renderer["title"])
            ?? InnerTubeDecode.runsTextTolerant(renderer["headline"])
            ?? ""
        let byline = bylineInfo(renderer)
        let lengthText = InnerTubeDecode.runsTextTolerant(renderer["lengthText"])?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let isLive = lengthText?.uppercased() == "LIVE" || hasLiveBadge(renderer)
        let duration = (isLive || lengthText == nil) ? nil : DurationFormat.parseClock(lengthText ?? "")
        let channelAvatar = InnerTubeDecode.array(
            at: ["avatar", "decoratedAvatarViewModel", "avatar", "avatarViewModel", "image", "sources"], in: renderer
        ) ?? InnerTubeDecode.array(
            at: ["channelThumbnailSupportedRenderers", "channelThumbnailWithLinkRenderer", "thumbnail", "thumbnails"], in: renderer
        ) ?? InnerTubeDecode.array(
            at: ["channelThumbnail", "thumbnails"], in: renderer
        )
        let channelAvatarURL = InnerTubeDecode.thumbnailURLTolerant(
            ["thumbnails": channelAvatar ?? []]
        ) ?? avatarURL(in: renderer)
let viewCount = InnerTubeDecode.runsTextTolerant(renderer["viewCountText"])
            ?? InnerTubeDecode.runsTextTolerant(renderer["shortViewCountText"])
        let shortViewCount = InnerTubeDecode.runsTextTolerant(renderer["shortViewCountText"])
            ?? InnerTubeDecode.runsTextTolerant(renderer["viewCountText"])
        return YouTubeVideo(
            videoId: videoId,
            title: title,
            channelTitle: byline?.title,
            channelId: byline?.channelId,
            durationSeconds: duration,
            thumbnailURL: InnerTubeDecode.thumbnailURLTolerant(renderer),
            channelAvatarURL: channelAvatarURL,
            viewCountText: viewCount,
            shortViewCountText: shortViewCount,
            publishedTimeText: InnerTubeDecode.runsTextTolerant(renderer["publishedTimeText"]),
            isLive: isLive,
            isShort: rendererKey == "reelItemRenderer" || isShort(renderer),
            notInterested: notInterested(inMenu: renderer["menu"] as? [String: Any]),
            watchedPercent: watchedPercent(in: renderer),
            dontRecommendChannel: dontRecommendChannel(inMenu: renderer["menu"] as? [String: Any]),
            scheduledStart: InnerTubeDecode.intFromStringOrInt(
                InnerTubeDecode.value(at: ["upcomingEventData", "startTime"], in: renderer)
            ).map { Date(timeIntervalSince1970: TimeInterval($0)) }
        )
    }

    /// YouTube's red bar: `percentDurationWatched` on older rows, `startPercent` on lockups
    static func watchedPercent(in renderer: [String: Any]) -> Int? {
        var percent: Int?
        walk(renderer) { node, key in
            guard percent == nil else { return }
            switch key {
            case "thumbnailOverlayResumePlaybackRenderer":
                percent = InnerTubeDecode.intFromStringOrInt(node["percentDurationWatched"])
            case "thumbnailOverlayProgressBarViewModel":
                percent = InnerTubeDecode.intFromStringOrInt(node["startPercent"])
            default:
                break
            }
        }
        return percent
    }

    static func channel(from renderer: [String: Any]) -> YouTubeChannel? {
        let title = InnerTubeDecode.runsTextTolerant(renderer["title"]) ?? ""
        guard !title.isEmpty else { return nil }
        var subscribers = InnerTubeDecode.runsTextTolerant(renderer["subscriberCountText"])
        var videoCount = InnerTubeDecode.runsTextTolerant(renderer["videoCountText"])
            ?? InnerTubeDecode.runsTextTolerant(renderer["videosCountText"])
        var handleText: String?
        // Search results shift the fields: the handle sits in
        // `subscriberCountText` and the subscriber count in `videoCountText`.
        if let text = subscribers, text.hasPrefix("@") {
            handleText = String(text.dropFirst())
            subscribers = videoCount
            videoCount = nil
        }
        let thumbnail = InnerTubeDecode.thumbnailURLTolerant(renderer)
        return YouTubeChannel(
            channelId: renderer["channelId"] as? String ?? channelIdFromNavigation(renderer),
            title: title,
            handle: handleText ?? handle(from: renderer),
            // Channel avatars come as protocol-relative URLs: add the scheme.
            thumbnailURL: thumbnail.map { $0.hasPrefix("//") ? "https:" + $0 : $0 },
            subscriberCountText: subscribers,
            videoCountText: videoCount,
            description: InnerTubeDecode.runsTextTolerant(renderer["descriptionSnippet"])
        )
    }

    static func playlist(from renderer: [String: Any]) -> YouTubePlaylist? {
        guard let playlistId = renderer["playlistId"] as? String, !playlistId.isEmpty else { return nil }
        let byline = bylineInfo(renderer)
        let count = InnerTubeDecode.runsTextTolerant(renderer["videoCountText"])
            ?? (renderer["videoCount"] as? String)
            ?? InnerTubeDecode.intFromStringOrInt(renderer["videoCount"]).map { "\($0) videos" }
        return YouTubePlaylist(
            playlistId: playlistId,
            title: InnerTubeDecode.runsTextTolerant(renderer["title"]) ?? "",
            // `playlistRenderer` nests its images: thumbnails[0].thumbnails.
            thumbnailURL: InnerTubeDecode.thumbnailURLTolerant(renderer)
                ?? InnerTubeDecode.thumbnailURLTolerant((renderer["thumbnails"] as? [[String: Any]])?.first),
            videoCountText: count,
            channelTitle: byline?.title,
            channelId: byline?.channelId
        )
    }

    // MARK: - Shared helpers

    /// (channel name, channel id) from any byline shape.
    static func bylineInfo(_ renderer: [String: Any]) -> (title: String, channelId: String?)? {
        for key in ["ownerText", "longBylineText", "shortBylineText"] {
            guard let text = renderer[key] as? [String: Any] else { continue }
            let runs = text["runs"] as? [[String: Any]] ?? []
            let title = runs.compactMap { $0["text"] as? String }.joined()
            guard !title.isEmpty else { continue }
            let channelId = runs.compactMap { run -> String? in
                guard let nav = run["navigationEndpoint"] as? [String: Any],
                      let browse = nav["browseEndpoint"] as? [String: Any] else { return nil }
                return browse["browseId"] as? String
            }.first
            return (title, channelId)
        }
        return nil
    }

    static func channelIdFromNavigation(_ renderer: [String: Any]) -> String? {
        guard let nav = renderer["navigationEndpoint"] as? [String: Any],
              let browse = nav["browseEndpoint"] as? [String: Any] else { return nil }
        return browse["browseId"] as? String
    }

    static func handle(from renderer: [String: Any]) -> String? {
        if let nav = renderer["navigationEndpoint"] as? [String: Any],
           let browse = nav["browseEndpoint"] as? [String: Any],
           let canonical = browse["canonicalBaseUrl"] as? String {
            return canonical.hasPrefix("/@") ? String(canonical.dropFirst(2)) : canonical
        }
        return nil
    }

    static func hasLiveBadge(_ renderer: [String: Any]) -> Bool {
        if let badges = renderer["badges"] as? [[String: Any]] {
            for entry in badges {
                let label = (entry["metadataBadgeRenderer"] as? [String: Any])?["label"] as? String
                if label?.uppercased() == "LIVE" { return true }
            }
        }
        if let overlays = renderer["thumbnailOverlays"] as? [[String: Any]] {
            for entry in overlays {
                if let status = entry["thumbnailOverlayTimeStatusRenderer"] as? [String: Any],
                   let text = InnerTubeDecode.runsTextTolerant(status["text"])?.uppercased(),
                   text == "LIVE" {
                    return true
                }
            }
        }
        return false
    }

    static func isShort(_ renderer: [String: Any]) -> Bool {
        InnerTubeDecode.dict(at: ["navigationEndpoint", "reelWatchEndpoint"], in: renderer) != nil
    }

    // MARK: - Recursive sweep

    /// Depth-first sweep. `visit` receives the dict that sits under `key`
    /// (arrays propagate their element key), so callers can pattern-match on
    /// renderer names regardless of nesting.
    static func walk(_ value: Any, key: String? = nil, _ visit: ([String: Any], String) -> Void) {
        if let dict = value as? [String: Any] {
            if let key { visit(dict, key) }
            for (childKey, child) in dict {
                walk(child, key: childKey, visit)
            }
        } else if let array = value as? [Any] {
            for element in array {
                walk(element, key: key, visit)
            }
        }
    }

    /// The `setVideoId` of `videoId` inside a playlist page
    /// (`VL…` browse response). `browse/edit_playlist` removal actions need
    /// this per-entry id, which the `YouTubeVideo` model doesn't carry.
    public static func setVideoId(forVideoId videoId: String, in json: [String: Any]) -> String? {
        var result: String?
        walk(json) { renderer, key in
            guard result == nil,
                  key == "playlistVideoRenderer" || key == "playlistPanelVideoRenderer",
                  renderer["videoId"] as? String == videoId,
                  let setVideoId = renderer["setVideoId"] as? String,
                  !setVideoId.isEmpty else { return }
            result = setVideoId
        }
        return result
    }

    /// Sweep for `keys`, deduping by the model's identity.
    static func collect<T: YouTubeIdentifiable>(
        in json: [String: Any],
        keys: Set<String>,
        _ extract: ([String: Any], String) -> T?
    ) -> [T] {
        var seen = Set<String>()
        var out: [T] = []
        walk(json) { renderer, key in
            guard keys.contains(key), let model = extract(renderer, key) else { return }
            if seen.insert(model.swiftyTubeIdentity).inserted {
                out.append(model)
            }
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
