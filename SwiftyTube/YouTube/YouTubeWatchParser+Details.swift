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
    static func details(in json: [String: Any]) -> YouTubeVideoDetails? {
        var dateText: String?
        var relativeDateText: String?
        var hashtags: [String] = []
        var subscriberCountText: String?
        var secondaryDescription: (String, [YouTubeTextLink])?
        var panelDescription: (String, [YouTubeTextLink])?
        var panelPublishDate: String?

        YouTubeFeedParser.walk(json) { renderer, key in
            switch key {
            case "videoPrimaryInfoRenderer":
                dateText = dateText ?? InnerTubeDecode.runsTextTolerant(renderer["dateText"])
                relativeDateText = relativeDateText
                    ?? InnerTubeDecode.runsTextTolerant(renderer["relativeDateText"])
                if hashtags.isEmpty {
                    hashtags = Self.hashtags(inSuperTitle: renderer["superTitleLink"])
                }
            case "videoSecondaryInfoRenderer":
                if subscriberCountText == nil {
                    let owner = InnerTubeDecode.dict(at: ["owner", "videoOwnerRenderer"], in: renderer)
                    subscriberCountText = InnerTubeDecode.runsTextTolerant(owner?["subscriberCountText"])
                }
                if secondaryDescription == nil {
                    secondaryDescription = Self.attributedText(renderer["attributedDescription"])
                        ?? Self.legacyRunsText(renderer["description"])
                }
            case "expandableVideoDescriptionBodyRenderer":
                if panelDescription == nil {
                    panelDescription = Self.attributedText(renderer["attributedDescriptionBodyText"])
                        ?? Self.legacyRunsText(renderer["descriptionBodyText"])
                }
            case "videoDescriptionHeaderRenderer":
                panelPublishDate = panelPublishDate ?? InnerTubeDecode.runsTextTolerant(renderer["publishDate"])
            default:
                break
            }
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
    static func linkTarget(from command: [String: Any]) -> YouTubeTextLink.Target? {
        if let watch = command["watchEndpoint"] as? [String: Any],
           let videoId = watch["videoId"] as? String, !videoId.isEmpty {
            return .video(
                videoId: videoId,
                startSeconds: InnerTubeDecode.intFromStringOrInt(watch["startTimeSeconds"])
            )
        }
        if let reel = command["reelWatchEndpoint"] as? [String: Any],
           let videoId = reel["videoId"] as? String, !videoId.isEmpty {
            return .video(videoId: videoId, startSeconds: nil)
        }
        if let browse = command["browseEndpoint"] as? [String: Any],
           let browseId = browse["browseId"] as? String, !browseId.isEmpty {
            return .browse(browseId: browseId, params: browse["params"] as? String)
        }
        if let url = InnerTubeDecode.string(at: ["urlEndpoint", "url"], in: command), !url.isEmpty {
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
    private static func attributedText(_ value: Any?) -> (String, [YouTubeTextLink])? {
        guard let dict = value as? [String: Any],
              let content = dict["content"] as? String,
              !content.isEmpty else { return nil }
        let runs = dict["commandRuns"] as? [[String: Any]] ?? []
        let links: [YouTubeTextLink] = runs.compactMap { run in
            guard let start = InnerTubeDecode.intFromStringOrInt(run["startIndex"]),
                  let length = InnerTubeDecode.intFromStringOrInt(run["length"]),
                  let command = InnerTubeDecode.dict(at: ["onTap", "innertubeCommand"], in: run),
                  let target = linkTarget(from: command) else { return nil }
            let link = YouTubeTextLink(startIndex: start, length: length, target: target)
            return link.range(in: content) == nil ? nil : link
        }
        return (content, links)
    }

    /// Legacy `{runs: [{text, navigationEndpoint?}]}` → text plus links.
    private static func legacyRunsText(_ value: Any?) -> (String, [YouTubeTextLink])? {
        guard let runs = (value as? [String: Any])?["runs"] as? [[String: Any]] else { return nil }
        var content = ""
        var links: [YouTubeTextLink] = []
        for run in runs {
            guard let text = run["text"] as? String else { continue }
            let start = content.utf16.count
            content += text
            if let endpoint = run["navigationEndpoint"] as? [String: Any],
               let target = linkTarget(from: endpoint) {
                links.append(YouTubeTextLink(startIndex: start, length: text.utf16.count, target: target))
            }
        }
        return content.isEmpty ? nil : (content, links)
    }

    /// Hashtags from the `superTitleLink` above the title ("#swift #ios").
    private static func hashtags(inSuperTitle value: Any?) -> [String] {
        guard let runs = (value as? [String: Any])?["runs"] as? [[String: Any]] else { return [] }
        return runs
            .compactMap { ($0["text"] as? String)?.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("#") && $0.count > 1 }
    }
}
