//
//  YouTubeWatchParser+Details.swift
//  SwiftyTube
//
//  Created by 686udjie on 04/12/2026.
//

import Foundation

// Description, upload date, subscriber count and hashtags from a `/next`
// response.
//
// The description lives in two places: `videoSecondaryInfoRenderer
// .attributedDescription` (current web) and the description engagement
// panel's `expandableVideoDescriptionBodyRenderer
// .attributedDescriptionBodyText`. Both are `{content, commandRuns}`, where
// each command run marks a UTF-16 range of `content` and carries the tap
// command. Older responses use `description.runs` with a
// `navigationEndpoint` per run instead.
public extension YouTubeWatchParser {
    /// Watch-page details, or nil when the response has none of them.
    static func details(in page: JSONNode) -> YouTubeVideoDetails? {
        var dateText: String?
        var relativeDateText: String?
        var hashtags: [String] = []
        var subscriberCountText: String?
        var secondaryDescription: (String, [YouTubeTextLink])?
        var panelDescription: (String, [YouTubeTextLink])?
        var panelPublishDate: String?

        page.forEach([
            "videoPrimaryInfoRenderer", "videoSecondaryInfoRenderer",
            "expandableVideoDescriptionBodyRenderer", "videoDescriptionHeaderRenderer"
        ]) { row, name in
            switch name {
            case 0:
                dateText = dateText ?? row["dateText"]?.text
                relativeDateText = relativeDateText ?? row["relativeDateText"]?.text
                if hashtags.isEmpty { hashtags = Self.hashtags(inSuperTitle: row["superTitleLink"]) }
            case 1:
                subscriberCountText = subscriberCountText
                    ?? row.at("owner", "videoOwnerRenderer", "subscriberCountText")?.text
                secondaryDescription = secondaryDescription
                    ?? attributedText(row["attributedDescription"]) ?? legacyRunsText(row["description"])
            case 2:
                panelDescription = panelDescription
                    ?? attributedText(row["attributedDescriptionBodyText"]) ?? legacyRunsText(row["descriptionBodyText"])
            default:
                panelPublishDate = panelPublishDate ?? row["publishDate"]?.text
            }
            return true
        }

        let (description, links) = secondaryDescription ?? panelDescription ?? ("", [])
        let details = YouTubeVideoDetails(
            description: description,
            descriptionLinks: links,
            dateText: dateText ?? panelPublishDate,
            relativeDateText: relativeDateText,
            subscriberCountText: subscriberCountText,
            hashtags: hashtags
        )
        let isEmpty = description.isEmpty
            && details.dateText == nil
            && relativeDateText == nil
            && subscriberCountText == nil
            && hashtags.isEmpty
        return isEmpty ? nil : details
    }

    /// The tap target of a command or navigation endpoint, if it is one of
    /// the link kinds `YouTubeTextLink` models.
    static func linkTarget(from command: JSONNode) -> YouTubeTextLink.Target? {
        if let watch = command["watchEndpoint"], let videoId = watch["videoId"]?.string, !videoId.isEmpty {
            return .video(videoId: videoId, startSeconds: watch["startTimeSeconds"]?.intOrText)
        }
        if let videoId = command.at("reelWatchEndpoint", "videoId")?.string, !videoId.isEmpty {
            return .video(videoId: videoId, startSeconds: nil)
        }
        if let browse = command["browseEndpoint"], let browseId = browse["browseId"]?.string, !browseId.isEmpty {
            return .browse(browseId: browseId, params: browse["params"]?.string)
        }
        if let url = command.at("urlEndpoint", "url")?.string, !url.isEmpty {
            return .url(unwrapRedirect(url))
        }
        return nil
    }

    /// Strips YouTube's `/redirect?q=<target>` wrapper and makes relative
    /// YouTube paths absolute.
    static func unwrapRedirect(_ url: String) -> String {
        if url.hasPrefix("/") {
            return "https://www.youtube.com\(url)"
        }
        guard let components = URLComponents(string: url),
              let host = components.host,
              host.hasSuffix("youtube.com"),
              components.path == "/redirect",
              let target = components.queryItems?.first(where: { $0.name == "q" })?.value,
              !target.isEmpty else { return url }
        return target
    }

    // MARK: - Internals

    /// `{content, commandRuns}` → text plus links.
    private static func attributedText(_ value: JSONNode?) -> (String, [YouTubeTextLink])? {
        guard let content = value?["content"]?.string, !content.isEmpty else { return nil }
        let links = (value?["commandRuns"]).elements.compactMap { run -> YouTubeTextLink? in
            guard let start = run["startIndex"]?.intOrText,
                  let length = run["length"]?.intOrText,
                  let target = run.at("onTap", "innertubeCommand").flatMap(linkTarget(from:)) else { return nil }
            let link = YouTubeTextLink(startIndex: start, length: length, target: target)
            return link.range(in: content) == nil ? nil : link
        }
        return (content, links)
    }

    /// Legacy `{runs: [{text, navigationEndpoint?}]}` → text plus links.
    private static func legacyRunsText(_ value: JSONNode?) -> (String, [YouTubeTextLink])? {
        var content = ""
        var links: [YouTubeTextLink] = []
        for run in (value?["runs"]).elements {
            guard let text = run["text"]?.string else { continue }
            let start = content.utf16.count
            content += text
            if let target = run["navigationEndpoint"].flatMap(linkTarget(from:)) {
                links.append(YouTubeTextLink(startIndex: start, length: text.utf16.count, target: target))
            }
        }
        return content.isEmpty ? nil : (content, links)
    }

    /// Hashtags from the `superTitleLink` above the title ("#swift #ios").
    private static func hashtags(inSuperTitle value: JSONNode?) -> [String] {
        (value?["runs"]).elements
            .compactMap { $0["text"]?.string?.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("#") && $0.count > 1 }
    }
}
