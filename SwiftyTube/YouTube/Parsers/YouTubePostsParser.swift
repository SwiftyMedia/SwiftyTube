//
//  YouTubePostsParser.swift
//  SwiftyTube
//
//  Created by 686udjie on 10/12/2026.
//

import Foundation

/// Posts from a channel's Posts tab (`browse` with the tab's `params`) and its continuations
public enum YouTubePostsParser: Sendable {
    /// Every post in the response, in order, deduped by id; a share carries the post it shares as its attachment
    public static func posts(in page: JSONNode) -> [YouTubePost] {
        var seen = Set<String>()
        var out: [YouTubePost] = []
        page.forEach(["backstagePostThreadRenderer"]) { row, _ in
            if let post = row["post"].flatMap(post(inThread:)), seen.insert(post.postId).inserted { out.append(post) }
            return true
        }
        return out
    }

    private static func post(inThread thread: JSONNode) -> YouTubePost? {
        if let row = thread["backstagePostRenderer"] ?? thread["postRenderer"] { return post(from: row) }
        return thread["sharedPostRenderer"].flatMap(sharedPost(from:))
    }

    /// A share as its sharer posted it, with the original post as its attachment
    static func sharedPost(from row: JSONNode) -> YouTubePost? {
        guard var share = post(from: row) else { return nil }
        // Shares keep their author and text under other keys than posts
        let name = row["displayName"]
        share.authorName = share.authorName ?? name?.text
        share.authorChannelId = share.authorChannelId ?? (name?["runs"]).elements
            .compactMap { $0.at("navigationEndpoint", "browseEndpoint", "browseId")?.string }.first
        share.authorAvatarURL = share.authorAvatarURL ?? row["thumbnail"]?.thumbnailURLWithScheme
        if share.text.isEmpty { share.text = row["content"]?.text ?? "" }
        if let original = row["originalPost"].flatMap(post(inThread:)) { share.attachment = .sharedPost(original) }
        return share
    }

    static func post(from row: JSONNode) -> YouTubePost? {
        guard let postId = row["postId"]?.string, !postId.isEmpty else { return nil }
        let buttons = row.at("actionButtons", "commentActionButtonsRenderer")
        let like = buttons?.at("likeButton", "toggleButtonRenderer")
        let dislike = buttons?.at("dislikeButton", "toggleButtonRenderer")
        let reply = buttons?.at("replyButton", "buttonRenderer")
        let detail = reply?.at("navigationEndpoint", "browseEndpoint")
        return YouTubePost(
            postId: postId,
            authorName: row["authorText"]?.text,
            authorChannelId: row.at("authorEndpoint", "browseEndpoint", "browseId")?.string,
            authorAvatarURL: row["authorThumbnail"]?.thumbnailURLWithScheme,
            text: row["contentText"]?.text ?? "",
            publishedTimeText: row["publishedTimeText"]?.text,
            likeCountText: row["voteCount"]?.text,
            commentCountText: reply?["text"]?.text,
            attachment: row["backstageAttachment"].flatMap(attachment),
            voteStatus: voteStatus(row, like: like, dislike: dislike),
            // Signed out the buttons only lead to sign-in, so every token is nil
            actions: YouTubePost.VoteActions(
                like: commentAction(in: like?["defaultServiceEndpoint"]),
                unlike: commentAction(in: like?["toggledServiceEndpoint"]),
                dislike: commentAction(in: dislike?["defaultServiceEndpoint"]),
                undislike: commentAction(in: dislike?["toggledServiceEndpoint"])
            ),
            commentsParams: detail?["browseId"]?.string == "FEpost_detail" ? detail?["params"]?.string : nil
        )
    }

    private static func voteStatus(_ row: JSONNode, like: JSONNode?, dislike: JSONNode?) -> YouTubePost.VoteStatus {
        switch row["voteStatus"]?.string {
        case "LIKE": return .like
        case "DISLIKE": return .dislike
        case "INDIFFERENT": return .none
        default: break
        }
        if like?["isToggled"]?.bool == true { return .like }
        return dislike?["isToggled"]?.bool == true ? .dislike : .none
    }

    /// YouTube sometimes wraps the action in a command list
    static func commentAction(in endpoint: JSONNode?) -> String? {
        endpoint?.first("performCommentActionEndpoint") { $0["action"]?.string != nil }?["action"]?.string
    }

    private static func attachment(_ node: JSONNode) -> YouTubePost.Attachment? {
        if let image = node["backstageImageRenderer"] {
            return pictureURL(image).map { .images([$0]) }
        }
        if let images = node.at("postMultiImageRenderer", "images") {
            let urls = images.elements.compactMap { $0["backstageImageRenderer"].flatMap(pictureURL) }
            return urls.isEmpty ? nil : .images(urls)
        }
        if let video = node["videoRenderer"] {
            return YouTubeFeedParser.video(from: video).map { .video($0) }
        }
        if let playlist = node["playlistRenderer"] {
            return YouTubeFeedParser.playlist(from: playlist).map { .playlist($0) }
        }
        guard let poll = node["pollRenderer"] else { return nil }
        let choices = poll["choices"].elements.compactMap(pollChoice)
        return choices.isEmpty ? nil : .poll(YouTubePost.Poll(totalVotesText: poll["totalVotes"]?.text, choices: choices))
    }

    private static func pollChoice(_ choice: JSONNode) -> YouTubePost.Poll.Choice? {
        guard let text = choice["text"]?.text else { return nil }
        return YouTubePost.Poll.Choice(
            text: text,
            imageURL: choice["image"]?.thumbnailURLWithScheme,
            percentageText: choice["votePercentage"]?.text,
            isSelected: choice["selected"]?.bool ?? false,
            selectAction: commentAction(in: choice["selectServiceEndpoint"]),
            deselectAction: commentAction(in: choice["deselectServiceEndpoint"]),
            percentageIfSelected: choice["votePercentageIfSelected"]?.text,
            percentageIfNotSelected: choice["votePercentageIfNotSelected"]?.text,
            ratioIfSelected: choice["voteRatioIfSelected"]?.double,
            ratioIfNotSelected: choice["voteRatioIfNotSelected"]?.double
        )
    }

    /// A post's picture, whole rather than YouTube's square crop
    private static func pictureURL(_ row: JSONNode) -> String? {
        row["image"]?.thumbnailURLWithScheme.map(uncropped)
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
