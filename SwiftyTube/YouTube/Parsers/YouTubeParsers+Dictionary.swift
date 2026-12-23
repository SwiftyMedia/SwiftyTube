//
//  YouTubeParsers+Dictionary.swift
//  SwiftyTube
//
//  Created by 686udjie on 23/12/2026.
//

import Foundation

// Every parser for code that still reads `[String: Any]`. Each call reads the page again, so prefer a `JSONNode`

extension JSONNode {
    /// `{}` when `json` isn't JSON. `keys` skips the parts of a big page nobody reads
    static func converted(_ json: [String: Any], only keys: Set<String>? = nil) -> JSONNode {
        let json = keys.map { keys in json.filter { keys.contains($0.key) } } ?? json
        return (try? JSONNode(dictionary: json)) ?? .empty
    }
}

@available(*, deprecated, message: "Read the page as a JSONNode")
public extension YouTubeWatchParser {
    static func watch(in json: [String: Any], videoId: String) -> YouTubeWatch {
        watch(in: .converted(json), videoId: videoId)
    }

    static func isSubscribed(in json: [String: Any]) -> Bool? { isSubscribed(in: .converted(json)) }
    static func transcript(in json: [String: Any]) -> [YouTubeTranscriptSegment] { transcript(in: .converted(json)) }
    static func relatedPage(in json: [String: Any]) -> YouTubeRelatedPage { relatedPage(in: .converted(json)) }
    static func details(in json: [String: Any]) -> YouTubeVideoDetails? { details(in: .converted(json)) }
    static func linkTarget(from command: [String: Any]) -> YouTubeTextLink.Target? { linkTarget(from: .converted(command)) }
}

// A player answer only comes as a dictionary
public extension YouTubeWatchParser {
    static func captionTracks(in json: [String: Any]) -> [YouTubeCaptionTrack] {
        captionTracks(in: .converted(json, only: ["captions"]))
    }

    static func captionLanguages(in json: [String: Any]) -> [YouTubeCaptionLanguage] {
        captionLanguages(in: .converted(json, only: ["captions"]))
    }

    static func storyboard(in json: [String: Any]) -> YouTubeStoryboard? {
        storyboard(in: .converted(json, only: ["storyboards"]))
    }
}

@available(*, deprecated, message: "Read the page as a JSONNode")
public extension YouTubeFeeds {
    static func channelTabs(in json: [String: Any]) -> [YouTubeChannelTab] {
        channelTabs(in: .converted(json, only: ["contents"]))
    }

    static func channelSearchParams(in json: [String: Any]) -> String? {
        channelSearchParams(in: .converted(json, only: ["contents"]))
    }
}

@available(*, deprecated, message: "Read the page as a JSONNode")
public extension YouTubeChannelParser {
    static func channelPage(in json: [String: Any]) -> YouTubeChannelPage { channelPage(in: .converted(json)) }
    static func avatarURL(in json: [String: Any]) -> String? { avatarURL(in: .converted(json)) }
}

@available(*, deprecated, message: "Read the page as a JSONNode")
public extension YouTubeExploreParser {
    static func page(in json: [String: Any]) -> YouTubeExplorePage { page(in: .converted(json)) }
}

@available(*, deprecated, message: "Read the page as a JSONNode")
public extension YouTubePlaylistPanelParser {
    static func panel(in json: [String: Any]) -> YouTubePlaylistPanel? { panel(in: .converted(json, only: ["contents"])) }
}

@available(*, deprecated, message: "Read the page as a JSONNode")
public extension YouTubeFeedParser {
    static func playlistAccess(in json: [String: Any]) -> YouTubePlaylistAccess {
        playlistAccess(in: .converted(json, only: ["contents", "header"]))
    }

    static func setVideoIds(in json: [String: Any]) -> [String: String] { setVideoIds(in: .converted(json)) }
}

@available(*, deprecated, message: "Read the page as a JSONNode")
public extension YouTubeHistoryParser {
    static func page(in json: [String: Any]) -> YouTubeHistoryPage { page(in: .converted(json)) }
}

@available(*, deprecated, message: "Read the page as a JSONNode")
public extension YouTubeHashtagParser {
    static func browseParams(inResolved json: [String: Any]) -> String? { browseParams(inResolved: .converted(json)) }
    static func page(in json: [String: Any], tag: String) -> YouTubeHashtagPage { page(in: .converted(json), tag: tag) }
}

@available(*, deprecated, message: "Read the page as a JSONNode")
public extension CommentsParser {
    static func findInitialCommentsToken(in json: [String: Any]) -> String? { findInitialCommentsToken(in: .converted(json)) }
    static func parseCommentsPage(_ json: [String: Any]) -> CommentsPage { parseCommentsPage(.converted(json)) }
    static func parseRepliesPage(_ json: [String: Any]) -> CommentRepliesPage { parseRepliesPage(.converted(json)) }
    static func replyParams(in json: [String: Any]) -> [String: String] { replyParams(in: .converted(json)) }
}

// So does the answer to posting a reply
public extension CommentsParser {
    static func createdReply(in json: [String: Any]) -> CommentItem? { createdReply(in: .converted(json)) }
}

@available(*, deprecated, message: "Read the page as a JSONNode")
public extension LiveChatParser {
    static func source(inNext json: [String: Any]) -> LiveChatSource? { source(inNext: .converted(json)) }
    static func unavailableMessage(inNext json: [String: Any]) -> String? { unavailableMessage(inNext: .converted(json)) }
    static func page(in json: [String: Any]) -> LiveChatPage { page(in: .converted(json)) }
    static func replayPage(in json: [String: Any]) -> LiveChatReplayPage { replayPage(in: .converted(json)) }
    static func sentMessage(in json: [String: Any]) -> LiveChatMessage? { sentMessage(in: .converted(json)) }
}

@available(*, deprecated, message: "Read the page as a JSONNode")
public extension YouTubePostsParser {
    static func posts(in json: [String: Any]) -> [YouTubePost] { posts(in: .converted(json)) }
}

@available(*, deprecated, message: "Read the page as a JSONNode")
public extension YouTubeAccountsParser {
    static func channels(in json: [String: Any]) -> [YouTubeChannelIdentity] { channels(in: .converted(json)) }
}

@available(*, deprecated, message: "Read the page as a JSONNode")
public extension YouTubeNotificationsParser {
    static func page(in json: [String: Any]) -> YouTubeNotificationsPage { page(in: .converted(json)) }
    static func unseenCount(in json: [String: Any]) -> Int? { unseenCount(in: .converted(json)) }
    static func target(in endpoint: [String: Any]) -> YouTubeNotification.Target? { target(in: .converted(endpoint)) }
    static func target(inResolved json: [String: Any]) -> YouTubeNotification.Target? { target(inResolved: .converted(json)) }
}
