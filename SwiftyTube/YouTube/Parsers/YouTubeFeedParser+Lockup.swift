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
    /// object directly (the renderer is not wrapped again).
    static func video(fromLockup row: JSONNode) -> YouTubeVideo? {
        guard let id = row["contentId"]?.string, !id.isEmpty,
              let type = row["contentType"]?.string, type.contains("VIDEO") else { return nil }
        let meta = row.at("metadata", "lockupMetadataViewModel")
        let info = lockupMetadata(meta)
        let badges = lockupBadges(row)
        return YouTubeVideo(
            videoId: id,
            title: lockupTitle(meta) ?? "",
            channelTitle: info.channelTitle,
            channelId: info.channelId ?? lockupAvatarChannelId(meta),
            durationSeconds: badges.seconds,
            thumbnailURL: lockupThumbnail(row),
            channelAvatarURL: lockupChannelAvatar(row, meta),
            viewCountText: info.viewCount,
            publishedTimeText: info.published,
            isLive: badges.isLive,
            // Shorts have a SHORT content type or a reel somewhere in their tap target
            isShort: type.uppercased().contains("SHORT") || row.contains("reelWatchEndpoint", where: { $0["videoId"] != nil }),
            notInterested: notInterested(inMenu: meta?["menuButton"]),
            watchedPercent: watchedPercent(in: row),
            dontRecommendChannel: dontRecommendChannel(inMenu: meta?["menuButton"])
        )
    }

    static func playlist(fromLockup row: JSONNode) -> YouTubePlaylist? {
        guard let id = row["contentId"]?.string, !id.isEmpty, let type = row["contentType"]?.string,
              // A station is one of YouTube Music's own mixes
              ["PLAYLIST", "ALBUM", "PODCAST", "STATION"].contains(where: type.contains) else { return nil }
        let meta = row.at("metadata", "lockupMetadataViewModel")
        let info = lockupMetadata(meta)
        return YouTubePlaylist(
            playlistId: id,
            title: lockupTitle(meta) ?? "",
            thumbnailURL: type.contains("STATION") ? mixCover(row) : lockupThumbnail(row),
            // Channel-tab lockups carry the count only on the thumbnail
            // badge ("3 videos"); their rows say "View full playlist".
            videoCountText: collectionBadgeText(row) ?? info.videoCount ?? info.viewCount,
            channelTitle: info.channelTitle,
            channelId: info.channelId
        )
    }

    /// `shortsLockupViewModel`: id in the reel watch endpoint, text in overlay.
    static func video(fromShortsLockup row: JSONNode) -> YouTubeVideo? {
        let command = row.at("onTap", "innertubeCommand")
        guard let id = command?.at("reelWatchEndpoint", "videoId")?.string ?? command?.at("watchEndpoint", "videoId")?.string,
              !id.isEmpty else { return nil }
        // Channel Shorts tabs nest the image in `thumbnailViewModel`; the reel
        // endpoint's first frame is the last resort.
        let sources = row.at("thumbnail", "sources") ?? row.at("thumbnail", "thumbnails")
            ?? row.at("thumbnailViewModel", "thumbnailViewModel", "image", "sources")
            ?? command?.at("reelWatchEndpoint", "thumbnail", "thumbnails")
        return YouTubeVideo(
            videoId: id,
            title: row.at("overlayMetadata", "primaryText", "content")?.string ?? "",
            thumbnailURL: sources?.largestSourceURL,
            viewCountText: row.at("overlayMetadata", "secondaryText", "content")?.string,
            isShort: true
        )
    }

    private static func lockupTitle(_ meta: JSONNode?) -> String? {
        meta?.at("title", "content")?.string ?? meta?["title"]?.text
    }

    // MARK: - Metadata rows

    /// Classified metadata from a lockup's rows.
    private struct LockupMetadata {
        var channelTitle: String?
        var channelId: String?
        var viewCount: String?
        var published: String?
        var videoCount: String?
    }

    /// Channel comes from a `commandRuns` browse link; the remaining parts are
    /// classified by keyword (views / videos / "… ago").
    private static func lockupMetadata(_ meta: JSONNode?) -> LockupMetadata {
        var info = LockupMetadata()
        for part in metadataParts(meta) {
            guard let text = part["text"], text.isObject else { continue }
            let content = text["content"]?.string?.trimmingCharacters(in: .whitespaces) ?? ""
            let links = text["commandRuns"].elements.compactMap {
                $0.at("onTap", "innertubeCommand", "browseEndpoint", "browseId")?.string
            }
            // "View full playlist" links to the playlist itself; it's an
            // action label, not metadata.
            if links.contains(where: { $0.hasPrefix("VL") }) { continue }
            if info.channelId == nil, let channelId = links.first(where: { $0.hasPrefix("UC") }) {
                info.channelTitle = info.channelTitle ?? (content.isEmpty ? nil : content)
                info.channelId = channelId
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
        return info
    }

    private static func metadataParts(_ meta: JSONNode?) -> [JSONNode] {
        (meta?.at("metadata", "contentMetadataViewModel", "metadataRows")).elements.flatMap { $0["metadataParts"].elements }
    }

    private static let bareCount = try? NSRegularExpression(pattern: #"^\d[\d.,]*\s?[KMB]?$"#, options: .caseInsensitive)

    /// "289K", "1.2B", "8,512": a number with at most a K/M/B suffix.
    private static func isBareCount(_ text: String) -> Bool {
        bareCount?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    // MARK: - Badges

    /// Length and LIVE share one badge, so one sweep reads both
    private static func lockupBadges(_ row: JSONNode) -> (seconds: Int?, isLive: Bool) {
        var seconds: Int?, isLive = false
        row.forEach(["thumbnailBadgeViewModel", "thumbnailOverlayTimeStatusRenderer"]) { badge, name in
            guard let text = name == 0 ? badge["text"]?.string : badge["text"]?.text else { return true }
            seconds = seconds ?? DurationFormat.parseClock(text)
            isLive = isLive || text.uppercased() == "LIVE"
            return true
        }
        return (seconds, isLive)
    }

    /// The "3 videos" / "12 episodes" badge on a playlist's stacked thumbnail.
    private static func collectionBadgeText(_ row: JSONNode) -> String? {
        row.at("contentImage", "collectionThumbnailViewModel")?.first("thumbnailBadgeViewModel") {
            $0["text"]?.string?.rangeOfCharacter(from: .decimalDigits) != nil
        }?["text"]?.string
    }

    // MARK: - Images

    /// Watch-next lockups name the channel without a link; the id is only
    /// on the avatar's tap target.
    private static func lockupAvatarChannelId(_ meta: JSONNode?) -> String? {
        let browseId = meta?.at(
            "image", "decoratedAvatarViewModel", "rendererContext", "commandContext", "onTap",
            "innertubeCommand", "browseEndpoint", "browseId"
        )?.string
        return browseId?.hasPrefix("UC") == true ? browseId : nil
    }

    /// Channel avatar from lockup metadata rows (WEB client).
    private static func lockupChannelAvatar(_ row: JSONNode, _ meta: JSONNode?) -> String? {
        // Some music/search lockups omit decoratedAvatarViewModel and place
        // the channel image directly in lockupMetadataViewModel.image. This
        // is safe because the video's thumbnail is separate under contentImage.
        if let url = meta?.at("image", "sources")?.largestSourceURL { return url }
        if let sources = meta?.at("image", "decoratedAvatarViewModel", "avatar", "avatarViewModel", "image", "sources") {
            return sources.largestSourceURL
        }
        if let url = avatarURL(in: row) { return url }
        for part in metadataParts(meta) {
            if let sources = part.at("thumbnail", "thumbnailViewModel", "image", "sources")
                ?? part.at("thumbnail", "image", "sources") ?? part.at("thumbnail", "thumbnails") {
                return sources.largestSourceURL
            }
        }
        return nil
    }

    private static func lockupThumbnail(_ row: JSONNode) -> String? {
        row.at("contentImage", "thumbnailViewModel", "image", "sources")?.largestSourceURL ?? collectionSources(row)?.largestSourceURL
    }

    /// The image on top of a playlist's stacked thumbnail
    private static func collectionSources(_ row: JSONNode) -> JSONNode? {
        row.at("contentImage", "collectionThumbnailViewModel", "primaryThumbnail", "thumbnailViewModel", "image", "sources")
    }

    /// A mix's largest cover is a 1.6 MB PNG, so this takes the smallest that's still sharp on a tile
    private static func mixCover(_ row: JSONNode) -> String? {
        let sharp = collectionSources(row).elements.filter { ($0["width"]?.int ?? 0) >= 480 }
        return sharp.min { ($0["width"]?.int ?? 0) < ($1["width"]?.int ?? 0) }?["url"]?.string ?? lockupThumbnail(row)
    }

    /// Finds avatar-specific image sources across WEB search renderer variants.
    /// It only returns images reached through avatar/channel-thumbnail keys, so
    /// a video's main thumbnail is never mistaken for its channel avatar.
    static func avatarURL(in node: JSONNode) -> String? {
        for (key, child) in node.members {
            if child.isObject {
                let name = key.lowercased()
                if name.contains("avatar") || name.contains("channelthumbnail"),
                   let url = child.at("image", "sources")?.largestSourceURL
                    ?? child.at("avatarViewModel", "image", "sources")?.largestSourceURL ?? child.thumbnailURL { return url }
                if let url = avatarURL(in: child) { return url }
            }
            for item in child.elements { if let url = avatarURL(in: item) { return url } }
        }
        return nil
    }
}
