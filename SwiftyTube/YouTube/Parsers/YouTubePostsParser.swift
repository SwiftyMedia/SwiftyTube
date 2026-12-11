//
//  YouTubePostsParser.swift
//  SwiftyTube
//
//  Created by 686udjie on 10/12/2026.
//

import Foundation

/// Posts from a channel's Posts tab (`browse` with the tab's `params`) and its continuations
public enum YouTubePostsParser: Sendable {
    /// Renderer keys a post comes in
    static let postKeys = ["backstagePostRenderer", "postRenderer"]

    /// Every post in the response, in order, deduped by id; a share carries the post it shares as its attachment
    public static func posts(in json: [String: Any]) -> [YouTubePost] {
        var seen = Set<String>()
        var out: [YouTubePost] = []
        YouTubeFeedParser.walk(json) { renderer, key in
            guard key == "backstagePostThreadRenderer",
                  let thread = renderer["post"] as? [String: Any],
                  let post = post(inThread: thread),
                  seen.insert(post.postId).inserted else { return }
            out.append(post)
        }
        return out
    }

    private static func post(inThread thread: [String: Any]) -> YouTubePost? {
        for key in postKeys {
            if let renderer = thread[key] as? [String: Any] {
                return post(from: renderer)
            }
        }
        if let shared = thread["sharedPostRenderer"] as? [String: Any] {
            return sharedPost(from: shared)
        }
        return nil
    }

    /// A share as its sharer posted it, with the original post as its attachment
    static func sharedPost(from renderer: [String: Any]) -> YouTubePost? {
        guard var share = post(from: renderer) else { return nil }
        // Shares keep their author and text under other keys than posts
        let name = renderer["displayName"]
        share.authorName = share.authorName ?? InnerTubeDecode.runsTextTolerant(name)
        share.authorChannelId = share.authorChannelId ?? browseId(inRuns: name)
        share.authorAvatarURL = share.authorAvatarURL ?? InnerTubeDecode.thumbnailURLWithScheme(renderer["thumbnail"])
        if share.text.isEmpty {
            share.text = InnerTubeDecode.runsTextTolerant(renderer["content"]) ?? ""
        }
        if let original = (renderer["originalPost"] as? [String: Any]).flatMap(post(inThread:)) {
            share.attachment = .sharedPost(original)
        }
        return share
    }

    /// The first channel a text's runs link to
    private static func browseId(inRuns text: Any?) -> String? {
        ((text as? [String: Any])?["runs"] as? [[String: Any]] ?? []).lazy
            .compactMap { InnerTubeDecode.string(at: ["navigationEndpoint", "browseEndpoint", "browseId"], in: $0) }
            .first
    }

    static func post(from renderer: [String: Any]) -> YouTubePost? {
        guard let postId = renderer["postId"] as? String, !postId.isEmpty else { return nil }
        let buttons = InnerTubeDecode.dict(at: ["actionButtons", "commentActionButtonsRenderer"], in: renderer) ?? [:]
        let reply = InnerTubeDecode.dict(at: ["replyButton", "buttonRenderer"], in: buttons)
        let commentCount = InnerTubeDecode.runsTextTolerant(reply?["text"])
        return YouTubePost(
            postId: postId,
            authorName: InnerTubeDecode.runsTextTolerant(renderer["authorText"]),
            authorChannelId: InnerTubeDecode.string(at: ["authorEndpoint", "browseEndpoint", "browseId"], in: renderer),
            authorAvatarURL: InnerTubeDecode.thumbnailURLWithScheme(renderer["authorThumbnail"]),
            text: InnerTubeDecode.runsTextTolerant(renderer["contentText"]) ?? "",
            publishedTimeText: InnerTubeDecode.runsTextTolerant(renderer["publishedTimeText"]),
            likeCountText: InnerTubeDecode.runsTextTolerant(renderer["voteCount"]),
            commentCountText: commentCount,
            attachment: (renderer["backstageAttachment"] as? [String: Any]).flatMap(attachment),
            voteStatus: voteStatus(renderer, buttons: buttons),
            actions: voteActions(buttons),
            commentsParams: reply.flatMap { postDetailParams(in: $0["navigationEndpoint"]) }
        )
    }

    private static func voteStatus(_ renderer: [String: Any], buttons: [String: Any]) -> YouTubePost.VoteStatus {
        switch renderer["voteStatus"] as? String {
        case "LIKE": return .like
        case "DISLIKE": return .dislike
        case "INDIFFERENT": return .none
        default: break
        }
        if toggle(buttons, "likeButton")?["isToggled"] as? Bool == true { return .like }
        if toggle(buttons, "dislikeButton")?["isToggled"] as? Bool == true { return .dislike }
        return .none
    }

    /// Signed out the buttons only lead to sign-in, so every token is nil
    private static func voteActions(_ buttons: [String: Any]) -> YouTubePost.VoteActions {
        let like = toggle(buttons, "likeButton")
        let dislike = toggle(buttons, "dislikeButton")
        return YouTubePost.VoteActions(
            like: commentAction(in: like?["defaultServiceEndpoint"]),
            unlike: commentAction(in: like?["toggledServiceEndpoint"]),
            dislike: commentAction(in: dislike?["defaultServiceEndpoint"]),
            undislike: commentAction(in: dislike?["toggledServiceEndpoint"])
        )
    }

    private static func toggle(_ buttons: [String: Any], _ key: String) -> [String: Any]? {
        InnerTubeDecode.dict(at: [key, "toggleButtonRenderer"], in: buttons)
    }

    /// First `performCommentActionEndpoint.action` under `value`; YouTube sometimes wraps it in a command list
    static func commentAction(in value: Any?, depth: Int = 0) -> String? {
        guard depth < 8 else { return nil }
        if let dict = value as? [String: Any] {
            if let action = InnerTubeDecode.string(at: ["performCommentActionEndpoint", "action"], in: dict) {
                return action
            }
            for nested in dict.values {
                if let action = commentAction(in: nested, depth: depth + 1) { return action }
            }
        } else if let array = value as? [Any] {
            for nested in array {
                if let action = commentAction(in: nested, depth: depth + 1) { return action }
            }
        }
        return nil
    }

    private static func postDetailParams(in endpoint: Any?) -> String? {
        guard let browse = (endpoint as? [String: Any])?["browseEndpoint"] as? [String: Any],
              browse["browseId"] as? String == "FEpost_detail" else { return nil }
        return browse["params"] as? String
    }

    private static func attachment(_ dict: [String: Any]) -> YouTubePost.Attachment? {
        if let image = dict["backstageImageRenderer"] as? [String: Any] {
            return pictureURL(image["image"]).map { .images([$0]) }
        }
        if let multi = dict["postMultiImageRenderer"] as? [String: Any] {
            let urls = (multi["images"] as? [[String: Any]] ?? []).compactMap {
                pictureURL(($0["backstageImageRenderer"] as? [String: Any])?["image"])
            }
            return urls.isEmpty ? nil : .images(urls)
        }
        if let video = dict["videoRenderer"] as? [String: Any] {
            return YouTubeFeedParser.video(from: video, rendererKey: "videoRenderer").map { .video($0) }
        }
        if let playlist = dict["playlistRenderer"] as? [String: Any] {
            return YouTubeFeedParser.playlist(from: playlist).map { .playlist($0) }
        }
        if let poll = dict["pollRenderer"] as? [String: Any] {
            let choices = (poll["choices"] as? [[String: Any]] ?? []).compactMap { choice -> YouTubePost.Poll.Choice? in
                guard let text = InnerTubeDecode.runsTextTolerant(choice["text"]) else { return nil }
                return YouTubePost.Poll.Choice(
                    text: text,
                    imageURL: InnerTubeDecode.thumbnailURLWithScheme(choice["image"]),
                    percentageText: InnerTubeDecode.runsTextTolerant(choice["votePercentage"]),
                    isSelected: choice["selected"] as? Bool ?? false,
                    selectAction: commentAction(in: choice["selectServiceEndpoint"]),
                    deselectAction: commentAction(in: choice["deselectServiceEndpoint"]),
                    percentageIfSelected: InnerTubeDecode.runsTextTolerant(choice["votePercentageIfSelected"]),
                    percentageIfNotSelected: InnerTubeDecode.runsTextTolerant(choice["votePercentageIfNotSelected"]),
                    ratioIfSelected: choice["voteRatioIfSelected"] as? Double,
                    ratioIfNotSelected: choice["voteRatioIfNotSelected"] as? Double
                )
            }
            guard !choices.isEmpty else { return nil }
            return .poll(YouTubePost.Poll(
                totalVotesText: InnerTubeDecode.runsTextTolerant(poll["totalVotes"]),
                choices: choices
            ))
        }
        return nil
    }

    /// A post's picture, whole rather than YouTube's square crop
    private static func pictureURL(_ value: Any?) -> String? {
        InnerTubeDecode.thumbnailURLWithScheme(value).map(uncropped)
    }

    /// Pictures come square-cropped ("…=s1130-c-fcrop64=1,…"); the same link without crop options is whole
    static func uncropped(_ url: String) -> String {
        guard let slash = url.range(of: "/", options: .backwards),
              let equals = url.range(of: "=", range: slash.upperBound..<url.endIndex) else { return url }
        let options = url[equals.upperBound...].split(separator: "-")
        guard options.contains("c") || options.contains(where: { $0.hasPrefix("fcrop") }) else { return url }
        let size = options.first
            .flatMap { $0.hasPrefix("s") ? Int($0.dropFirst()) : nil }
            .map { min($0, 2048) } ?? 1600
        return url[..<equals.lowerBound] + "=s\(size)"
    }
}
