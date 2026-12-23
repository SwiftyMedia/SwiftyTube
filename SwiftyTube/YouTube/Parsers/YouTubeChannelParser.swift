//
//  YouTubeChannelParser.swift
//  SwiftyTube
//
//  Created by 686udjie on 17/10/2026.
//

import Foundation

/// Parsers for a channel landing page (`browseId: "UC..."`).
public enum YouTubeChannelParser: Sendable {
    public static func channelPage(in page: JSONNode) -> YouTubeChannelPage {
        let (parsed, banner) = header(in: page)
        var channel = parsed
        if let vanity = vanityHandle(in: page) {
            channel?.handle = vanity
        }
        return YouTubeChannelPage(
            channel: channel,
            bannerURL: banner,
            tabs: YouTubeFeeds.channelTabs(in: page),
            videos: YouTubeFeedParser.videos(in: page),
            playlists: YouTubeFeedParser.playlists(in: page),
            continuation: YouTubeFeedParser.continuation(in: page)
        )
    }

    /// Header info from either the legacy `c4TabbedHeaderRenderer` or the
    /// newer `pageHeaderRenderer`.
    static func header(in page: JSONNode) -> (YouTubeChannel?, String?) {
        if let c4 = page.at("header", "c4TabbedHeaderRenderer") { return legacyHeader(c4) }
        return page.at("header", "pageHeaderRenderer").map(pageHeader) ?? (nil, nil)
    }

    private static func legacyHeader(_ c4: JSONNode) -> (YouTubeChannel?, String?) {
        let texts = metadataTexts(in: c4) + [c4["subscriberCountText"]?.text, c4["videosCountText"]?.text].compactMap { $0 }
        let counts = classifyCounts(texts)
        let channel = YouTubeChannel(
            channelId: c4["channelId"]?.string ?? channelId(in: c4),
            title: c4["title"]?.text ?? "",
            handle: handle(in: c4),
            thumbnailURL: c4.at("avatar", "thumbnails")?.largestSourceURL,
            subscriberCountText: counts.subscribers,
            videoCountText: counts.videos
        )
        return (channel.title.isEmpty ? nil : channel, bannerURL(c4))
    }

    private static func pageHeader(_ page: JSONNode) -> (YouTubeChannel?, String?) {
        let viewModel = page.at("content", "pageHeaderViewModel") ?? page
        let texts = metadataTexts(in: page)
        let counts = classifyCounts(texts)
        let channel = YouTubeChannel(
            channelId: channelId(in: page),
            title: page["pageTitle"]?.string
                ?? viewModel.at("title", "dynamicTextViewModel", "text", "content")?.string ?? "",
            handle: handleText(in: texts) ?? handle(in: page),
            thumbnailURL: avatarURL(under: viewModel) ?? avatarURL(under: page),
            subscriberCountText: counts.subscribers,
            videoCountText: counts.videos,
            description: viewModel.at("description", "descriptionPreviewViewModel", "description", "content")?.string
        )
        return (channel.title.isEmpty ? nil : channel, bannerURL(page) ?? bannerURL(viewModel))
    }

    // MARK: - Helpers

    /// Finds a channel avatar in a channel browse response. New WEB headers
    /// have appeared with several nested avatar/image layouts, so keep this
    /// search scoped to the header before falling back to the full response.
    public static func avatarURL(in page: JSONNode) -> String? {
        page["header"].flatMap(avatarURL(under:)) ?? avatarURL(under: page)
    }

    private static func avatarURL(under node: JSONNode) -> String? {
        for sources in [
            node.at("image", "sources"), node.at("image", "avatarViewModel", "image", "sources"),
            node.at("avatar", "avatarViewModel", "image", "sources")
        ] {
            if let sources { return sources.largestSourceURL }
        }
        // Avatar keys first and never the banner, which has an image too
        var avatars: [JSONNode] = [], others: [JSONNode] = []
        for (key, value) in node.members {
            let key = key.lowercased()
            if key.contains("banner") { continue }
            if key.contains("avatar") || key.contains("channelthumbnail") { avatars.append(value) } else { others.append(value) }
        }
        for value in avatars + others {
            if value.isObject {
                if let url = avatarURL(under: value) { return url }
            } else {
                for child in value.elements { if let url = avatarURL(under: child) { return url } }
            }
        }
        return nil
    }

    private static func bannerURL(_ node: JSONNode) -> String? {
        let banner = node["banner"]
        let sources = banner?.at("imageBannerViewModel", "image", "sources") ?? banner?.at("image", "sources")
        return (sources ?? banner?["thumbnails"])?.largestSourceURL
    }

    private static func metadataTexts(in node: JSONNode) -> [String] {
        var texts: [String] = []
        node.forEach(["metadataParts"]) { part, _ in
            let text = part.at("text", "content")?.string ?? ""
            texts += text.components(separatedBy: "•").map { $0.trimmingCharacters(in: .whitespaces) }
            return true
        }
        return texts
    }

    private static func classifyCounts(_ texts: [String]) -> (subscribers: String?, videos: String?) {
        var subscribers: String?
        var videos: String?
        for text in texts {
            let lower = text.lowercased()
            if lower.contains("subscriber"), subscribers == nil {
                subscribers = text
            } else if lower.contains("video"), videos == nil {
                videos = text
            }
        }
        return (subscribers, videos)
    }

    private static func channelId(in node: JSONNode) -> String? {
        node.first("browseEndpoint") { $0["browseId"]?.string?.hasPrefix("UC") == true }?["browseId"]?.string
    }

    /// The channel's own handle from the page metadata
    /// (`"vanityChannelUrl": "http://www.youtube.com/@AsmonTV"`).
    private static func vanityHandle(in page: JSONNode) -> String? {
        guard let url = page.at("metadata", "channelMetadataRenderer", "vanityChannelUrl")?.string,
              let range = url.range(of: "/@") else { return nil }
        let handle = url[range.upperBound...].split(separator: "/").first.map(String.init)
        return handle?.isEmpty == false ? handle : nil
    }

    /// The header's "@handle" metadata row, as shown on the page.
    private static func handleText(in texts: [String]) -> String? {
        texts.first { $0.hasPrefix("@") && $0.count > 1 && !$0.contains(" ") }.map { String($0.dropFirst()) }
    }

    /// Last resort: a header link that carries a canonical URL. Signed-in
    /// headers can have none, and attribution links may point at sister
    /// channels, so the two sources above come first.
    private static func handle(in node: JSONNode) -> String? {
        var handle: String?
        node.forEach(["browseEndpoint"]) { link, _ in
            guard let path = link["canonicalBaseUrl"]?.string, path.hasPrefix("/@") else { return true }
            // Links into a tab ("/@Tectone/community") carry the tab too.
            handle = path.dropFirst(2).split(separator: "/").first.map(String.init)
            return handle == nil
        }
        return handle
    }
}
