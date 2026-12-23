//
//  YouTubeFeedParser+Lockup.swift
//  SwiftyTube
//
//  Created by 686udjie on 30/11/2026.
//

import Foundation

/// `lockupViewModel` / `shortsLockupViewModel` parsing — the newer
/// home/search/channel renderer shape. Split from `YouTubeFeedParser`.
extension YouTubeFeedParser {
    // MARK: - lockupViewModel (newer home/search/channel shape)

    /// `lockupViewModel` carries a video when `contentType` says so; reads the
    /// dict directly (the renderer is not wrapped again).
    static func video(fromLockup lockup: [String: Any]) -> YouTubeVideo? {
        guard let contentId = lockup["contentId"] as? String, !contentId.isEmpty else { return nil }
        guard (lockup["contentType"] as? String ?? "").contains("VIDEO") else { return nil }
        let meta = InnerTubeDecode.dict(at: ["metadata", "lockupMetadataViewModel"], in: lockup)
        let info = lockupMetadata(lockup)
        return YouTubeVideo(
            videoId: contentId,
            title: lockupTitle(meta) ?? "",
            channelTitle: info.channelTitle,
            channelId: info.channelId ?? lockupAvatarChannelId(lockup),
            durationSeconds: lockupDuration(lockup),
            thumbnailURL: lockupThumbnail(lockup),
            channelAvatarURL: lockupChannelAvatar(lockup),
            viewCountText: info.viewCount,
            publishedTimeText: info.published,
            isLive: lockupIsLive(lockup),
            isShort: lockupIsShort(lockup),
            notInterested: notInterested(inLockup: lockup),
            watchedPercent: watchedPercent(in: lockup),
            dontRecommendChannel: dontRecommendChannel(inLockup: lockup)
        )
    }

    static func playlist(fromLockup lockup: [String: Any]) -> YouTubePlaylist? {
        guard let contentId = lockup["contentId"] as? String, !contentId.isEmpty else { return nil }
        let type = lockup["contentType"] as? String ?? ""
        // A station is one of YouTube Music's own mixes
        guard ["PLAYLIST", "ALBUM", "PODCAST", "STATION"].contains(where: type.contains) else { return nil }
        let meta = InnerTubeDecode.dict(at: ["metadata", "lockupMetadataViewModel"], in: lockup)
        let info = lockupMetadata(lockup)
        return YouTubePlaylist(
            playlistId: contentId,
            title: lockupTitle(meta) ?? "",
            thumbnailURL: type.contains("STATION") ? mixCover(lockup) : lockupThumbnail(lockup),
            // Channel-tab lockups carry the count only on the thumbnail
            // badge ("3 videos"); their rows say "View full playlist".
            videoCountText: collectionBadgeText(lockup) ?? info.videoCount ?? info.viewCount,
            channelTitle: info.channelTitle,
            channelId: info.channelId
        )
    }

    /// `shortsLockupViewModel`: id in the reel watch endpoint, text in overlay.
    static func video(fromShortsLockup renderer: [String: Any]) -> YouTubeVideo? {
        let videoId = InnerTubeDecode.string(
            at: ["onTap", "innertubeCommand", "reelWatchEndpoint", "videoId"], in: renderer
        ) ?? InnerTubeDecode.string(at: ["onTap", "innertubeCommand", "watchEndpoint", "videoId"], in: renderer)
        guard let videoId, !videoId.isEmpty else { return nil }
        let overlay = InnerTubeDecode.dict(at: ["overlayMetadata"], in: renderer) ?? [:]
        // Channel Shorts tabs nest the image in `thumbnailViewModel`; the reel
        // endpoint's first frame is the last resort.
        let sources = InnerTubeDecode.array(at: ["thumbnail", "sources"], in: renderer)
            ?? InnerTubeDecode.array(at: ["thumbnail", "thumbnails"], in: renderer)
            ?? InnerTubeDecode.array(at: ["thumbnailViewModel", "thumbnailViewModel", "image", "sources"], in: renderer)
            ?? InnerTubeDecode.array(
                at: ["onTap", "innertubeCommand", "reelWatchEndpoint", "thumbnail", "thumbnails"], in: renderer
            )
        return YouTubeVideo(
            videoId: videoId,
            title: InnerTubeDecode.string(at: ["primaryText", "content"], in: overlay) ?? "",
            thumbnailURL: sourceURL(sources),
            viewCountText: InnerTubeDecode.string(at: ["secondaryText", "content"], in: overlay),
            isShort: true
        )
    }

    private static func lockupTitle(_ meta: [String: Any]?) -> String? {
        guard let title = meta?["title"] as? [String: Any] else { return nil }
        if let content = title["content"] as? String { return content }
        return InnerTubeDecode.runsTextTolerant(title)
    }

    /// Classified metadata from a lockup's rows.
    struct LockupMetadata {
        var channelTitle: String?
        var channelId: String?
        var viewCount: String?
        var published: String?
        var videoCount: String?
    }

    /// Channel comes from a `commandRuns` browse link; the remaining parts are
    /// classified by keyword (views / videos / "… ago").
    static func lockupMetadata(_ lockup: [String: Any]) -> LockupMetadata {
        var info = LockupMetadata()
        guard let container = InnerTubeDecode.dict(
            at: ["metadata", "lockupMetadataViewModel", "metadata", "contentMetadataViewModel"],
            in: lockup
        ), let rows = container["metadataRows"] as? [[String: Any]] else { return info }
        for row in rows {
            for part in (row["metadataParts"] as? [[String: Any]]) ?? [] {
                guard let text = InnerTubeDecode.dict(at: ["text"], in: part) else { continue }
                let content = (text["content"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
                // "View full playlist" links to the playlist itself; it's an
                // action label, not metadata.
                if linksToPlaylist(text) { continue }
                if let browseId = channelLink(in: text), info.channelId == nil {
                    info.channelTitle = info.channelTitle ?? (content.isEmpty ? nil : content)
                    info.channelId = browseId
                    continue
                }
                guard !content.isEmpty else { continue }
                let lower = content.lowercased()
                if lower.contains("view") || lower.contains("subscriber") || lower.contains("watching") {
                    info.viewCount = info.viewCount ?? content
                } else if info.channelTitle != nil, isBareCount(content) {
                    // Watch-next lockups give the count alone ("289K"),
                    // next to a short date ("1d ago").
                    info.viewCount = info.viewCount ?? "\(content) views"
                } else if lower.contains("video") {
                    info.videoCount = info.videoCount ?? content
                } else if lower.contains("ago") {
                    info.published = info.published ?? content
                } else if info.channelTitle == nil {
                    info.channelTitle = content
                } else {
                    info.published = info.published ?? content
                }
            }
        }
        return info
    }

    /// "289K", "1.2B", "8,512": a number with at most a K/M/B suffix.
    private static func isBareCount(_ text: String) -> Bool {
        text.range(of: #"^\d[\d.,]*\s?[KMB]?$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func linksToPlaylist(_ text: [String: Any]) -> Bool {
        guard let runs = text["commandRuns"] as? [[String: Any]] else { return false }
        return runs.contains { run in
            InnerTubeDecode.string(at: ["onTap", "innertubeCommand", "browseEndpoint", "browseId"], in: run)?
                .hasPrefix("VL") == true
        }
    }

    /// The "3 videos" / "12 episodes" badge on a playlist's stacked thumbnail.
    private static func collectionBadgeText(_ lockup: [String: Any]) -> String? {
        guard let image = InnerTubeDecode.dict(at: ["contentImage", "collectionThumbnailViewModel"], in: lockup)
        else { return nil }
        var text: String?
        walk(image) { renderer, key in
            guard text == nil, key == "thumbnailBadgeViewModel",
                  let badge = renderer["text"] as? String,
                  badge.rangeOfCharacter(from: .decimalDigits) != nil else { return }
            text = badge
        }
        return text
    }

    private static func channelLink(in text: [String: Any]) -> String? {
        guard let runs = text["commandRuns"] as? [[String: Any]] else { return nil }
        return runs.compactMap { run -> String? in
            InnerTubeDecode.string(at: ["onTap", "innertubeCommand", "browseEndpoint", "browseId"], in: run)
        }.first { $0.hasPrefix("UC") }
    }

    /// Watch-next lockups name the channel without a link; the id is only
    /// on the avatar's tap target.
    static func lockupAvatarChannelId(_ lockup: [String: Any]) -> String? {
        let browseId = InnerTubeDecode.string(
            at: [
                "metadata", "lockupMetadataViewModel", "image", "decoratedAvatarViewModel",
                "rendererContext", "commandContext", "onTap", "innertubeCommand",
                "browseEndpoint", "browseId"
            ], in: lockup
        )
        return browseId?.hasPrefix("UC") == true ? browseId : nil
    }

    /// Channel avatar from lockup metadata rows (WEB client).
    static func lockupChannelAvatar(_ lockup: [String: Any]) -> String? {
        // Some music/search lockups omit decoratedAvatarViewModel and place
        // the channel image directly in lockupMetadataViewModel.image. This
        // is safe because the video's thumbnail is separate under contentImage.
        if let sources = InnerTubeDecode.array(
            at: ["metadata", "lockupMetadataViewModel", "image", "sources"],
            in: lockup
        ), let url = sourceURL(sources) {
            return url
        }

        if let sources = InnerTubeDecode.array(
            at: [
                "metadata", "lockupMetadataViewModel", "image",
                "decoratedAvatarViewModel", "avatar", "avatarViewModel",
                "image", "sources"
            ], in: lockup
        ) {
            return sourceURL(sources)
        }

        if let url = avatarURL(in: lockup) {
            return url
        }

        guard let container = InnerTubeDecode.dict(
            at: ["metadata", "lockupMetadataViewModel", "metadata", "contentMetadataViewModel"],
            in: lockup
        ), let rows = container["metadataRows"] as? [[String: Any]] else {
            return nil
        }
        for row in rows {
            for part in (row["metadataParts"] as? [[String: Any]]) ?? [] {
                if let sources = InnerTubeDecode.array(at: ["thumbnail", "thumbnailViewModel", "image", "sources"], in: part) {
                    return sourceURL(sources)
                }
                if let sources = InnerTubeDecode.array(at: ["thumbnail", "image", "sources"], in: part) {
                    return sourceURL(sources)
                }
                if let sources = InnerTubeDecode.array(at: ["thumbnail", "thumbnails"], in: part) {
                    return sourceURL(sources)
                }
            }
        }
        return nil
    }

    private static func lockupThumbnail(_ lockup: [String: Any]) -> String? {
        // contentImage.thumbnailViewModel.image.sources, or the collection
        // variant's primaryThumbnail.
        if let sources = InnerTubeDecode.array(
            at: ["contentImage", "thumbnailViewModel", "image", "sources"], in: lockup
        ), let url = sourceURL(sources) {
            return url
        }
        if let sources = InnerTubeDecode.array(
            at: [
                "contentImage", "collectionThumbnailViewModel", "primaryThumbnail",
                "thumbnailViewModel", "image", "sources"
            ], in: lockup
        ) {
            return sourceURL(sources)
        }
        return nil
    }

    /// A mix's largest cover is a 1.6 MB PNG, so this takes the smallest that's still sharp on a tile
    private static func mixCover(_ lockup: [String: Any]) -> String? {
        let sources = InnerTubeDecode.array(
            at: [
                "contentImage", "collectionThumbnailViewModel", "primaryThumbnail",
                "thumbnailViewModel", "image", "sources"
            ], in: lockup
        ) ?? []
        let sharp = sources.filter { ($0["width"] as? Int ?? 0) >= 480 }
        let smallest = sharp.min { ($0["width"] as? Int ?? 0) < ($1["width"] as? Int ?? 0) }
        return smallest?["url"] as? String ?? lockupThumbnail(lockup)
    }

    static func sourceURL(_ sources: [[String: Any]]?) -> String? {
        sources?.max {
            ((($0["width"] as? Int) ?? 0) * (($0["height"] as? Int) ?? 0))
                < ((($1["width"] as? Int) ?? 0) * (($1["height"] as? Int) ?? 0))
        }?["url"] as? String
    }

    /// Finds avatar-specific image sources across WEB search renderer variants.
    /// It only returns images reached through avatar/channel-thumbnail keys, so
    /// a video's main thumbnail is never mistaken for its channel avatar.
    static func avatarURL(in value: Any) -> String? {
        guard let dict = value as? [String: Any] else { return nil }
        for (key, child) in dict {
            let lowerKey = key.lowercased()
            if lowerKey.contains("avatar") || lowerKey.contains("channelthumbnail") {
                if let childDict = child as? [String: Any] {
                    if let sources = InnerTubeDecode.array(at: ["image", "sources"], in: childDict),
                       let url = sourceURL(sources) { return url }
                    if let sources = InnerTubeDecode.array(at: ["avatarViewModel", "image", "sources"], in: childDict),
                       let url = sourceURL(sources) { return url }
                    if let url = InnerTubeDecode.thumbnailURLTolerant(childDict) { return url }
                }
                if let childArray = child as? [[String: Any]] {
                    for item in childArray {
                        if let url = avatarURL(in: item) { return url }
                    }
                }
            }
            if let childDict = child as? [String: Any], let url = avatarURL(in: childDict) { return url }
            if let childArray = child as? [[String: Any]] {
                for item in childArray {
                    if let url = avatarURL(in: item) { return url }
                }
            }
        }
        return nil
    }

    private static func lockupDuration(_ lockup: [String: Any]) -> Int? {
        var seconds: Int?
        walk(lockup) { renderer, key in
            guard seconds == nil else { return }
            if key == "thumbnailBadgeViewModel", let text = renderer["text"] as? String {
                seconds = DurationFormat.parseClock(text)
            } else if key == "thumbnailOverlayTimeStatusRenderer",
                      let text = InnerTubeDecode.runsTextTolerant(renderer["text"]) {
                seconds = DurationFormat.parseClock(text)
            }
        }
        return seconds
    }

    private static func lockupIsLive(_ lockup: [String: Any]) -> Bool {
        var live = false
        walk(lockup) { renderer, key in
            guard !live else { return }
            if key == "thumbnailBadgeViewModel",
               let text = renderer["text"] as? String, text.uppercased() == "LIVE" {
                live = true
            } else if key == "thumbnailOverlayTimeStatusRenderer",
                      let text = InnerTubeDecode.runsTextTolerant(renderer["text"]),
                      text.uppercased() == "LIVE" {
                live = true
            }
        }
        return live
    }

    /// Shorts surface as `lockupViewModel` with a SHORT content type or a
    /// reelWatchEndpoint anywhere in their tap target.
    static func lockupIsShort(_ lockup: [String: Any]) -> Bool {
        if let contentType = lockup["contentType"] as? String,
           contentType.uppercased().contains("SHORT") {
            return true
        }
        var isShort = false
        walk(lockup) { renderer, key in
            if key == "reelWatchEndpoint", renderer["videoId"] != nil {
                isShort = true
            }
        }
        return isShort
    }

}
