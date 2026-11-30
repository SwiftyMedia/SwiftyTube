//
//  YouTubeModels.swift
//  SwiftyTube
//
//  Created by 686udjie on 17/10/2026.
//

import Foundation

/// A video row anywhere on a YouTube surface (home, search, watch, channel).
public struct YouTubeVideo: Sendable, Hashable, Codable {
    public var videoId: String
    public var title: String
    public var channelTitle: String?
    public var channelId: String?
    public var durationSeconds: Int?
    public var thumbnailURL: String?
    public var channelAvatarURL: String?
    public var viewCountText: String?
    public var shortViewCountText: String?
    public var publishedTimeText: String?
    public var likeCountText: String?
    public var isLive: Bool
    public var isShort: Bool

    public init(
        videoId: String,
        title: String,
        channelTitle: String? = nil,
        channelId: String? = nil,
        durationSeconds: Int? = nil,
        thumbnailURL: String? = nil,
        channelAvatarURL: String? = nil,
        viewCountText: String? = nil,
        shortViewCountText: String? = nil,
        publishedTimeText: String? = nil,
        likeCountText: String? = nil,
        isLive: Bool = false,
        isShort: Bool = false
    ) {
        self.videoId = videoId
        self.title = title
        self.channelTitle = channelTitle
        self.channelId = channelId
        self.durationSeconds = durationSeconds
        self.thumbnailURL = thumbnailURL
        self.channelAvatarURL = channelAvatarURL
        self.viewCountText = viewCountText
        self.shortViewCountText = shortViewCountText
        self.publishedTimeText = publishedTimeText
        self.likeCountText = likeCountText
        self.isLive = isLive
        self.isShort = isShort
    }
}

/// A channel row (search, subscriptions, channel header).
public struct YouTubeChannel: Sendable, Hashable, Codable {
    public var channelId: String?
    public var title: String
    public var handle: String?
    public var thumbnailURL: String?
    public var subscriberCountText: String?
    public var videoCountText: String?
    public var description: String?

    public init(
        channelId: String? = nil,
        title: String,
        handle: String? = nil,
        thumbnailURL: String? = nil,
        subscriberCountText: String? = nil,
        videoCountText: String? = nil,
        description: String? = nil
    ) {
        self.channelId = channelId
        self.title = title
        self.handle = handle
        self.thumbnailURL = thumbnailURL
        self.subscriberCountText = subscriberCountText
        self.videoCountText = videoCountText
        self.description = description
    }
}

/// A playlist row (search, channel, library).
public struct YouTubePlaylist: Sendable, Hashable, Codable {
    public var playlistId: String
    public var title: String
    public var thumbnailURL: String?
    public var videoCountText: String?
    public var channelTitle: String?
    public var channelId: String?

    public init(
        playlistId: String,
        title: String,
        thumbnailURL: String? = nil,
        videoCountText: String? = nil,
        channelTitle: String? = nil,
        channelId: String? = nil
    ) {
        self.playlistId = playlistId
        self.title = title
        self.thumbnailURL = thumbnailURL
        self.videoCountText = videoCountText
        self.channelTitle = channelTitle
        self.channelId = channelId
    }
}

/// A titled carousel on the home / channel page.
public struct YouTubeShelf: Sendable, Hashable, Codable {
    public var title: String?
    public var subtitle: String?
    public var videos: [YouTubeVideo]
    public var playlists: [YouTubePlaylist]

    public init(
        title: String? = nil,
        subtitle: String? = nil,
        videos: [YouTubeVideo] = [],
        playlists: [YouTubePlaylist] = []
    ) {
        self.title = title
        self.subtitle = subtitle
        self.videos = videos
        self.playlists = playlists
    }
}

/// One page of the Shorts reel sequence.
public struct YouTubeShortsPage: Sendable, Hashable, Codable {
    public var videoIds: [String]
    /// Per-short metadata parsed from each entry's embedded player response.
    /// Empty when the response carried no `unserializedPrefetchData`.
    public var videos: [YouTubeVideo]
    public var continuation: String?

    public init(
        videoIds: [String] = [],
        videos: [YouTubeVideo] = [],
        continuation: String? = nil
    ) {
        self.videoIds = videoIds
        self.videos = videos
        self.continuation = continuation
    }
}

/// Mixed results of a `/search` call.
public struct YouTubeSearchResults: Sendable, Hashable, Codable {
    public var videos: [YouTubeVideo]
    public var channels: [YouTubeChannel]
    public var playlists: [YouTubePlaylist]
    public var estimatedResults: Int?
    public var continuation: String?
    /// YouTube's spelling/alternate suggestion (`didYouMean` / `showingResultsFor`
    /// renderers), when it corrected the query.
    public var correctedQuery: String?

    public init(
        videos: [YouTubeVideo] = [],
        channels: [YouTubeChannel] = [],
        playlists: [YouTubePlaylist] = [],
        estimatedResults: Int? = nil,
        continuation: String? = nil,
        correctedQuery: String? = nil
    ) {
        self.videos = videos
        self.channels = channels
        self.playlists = playlists
        self.estimatedResults = estimatedResults
        self.continuation = continuation
        self.correctedQuery = correctedQuery
    }
}

/// A chapter marker from the watch page.
public struct YouTubeChapter: Sendable, Hashable, Codable {
    public var title: String
    public var startSeconds: Int
    public var thumbnailURL: String?

    public init(title: String, startSeconds: Int, thumbnailURL: String? = nil) {
        self.title = title
        self.startSeconds = startSeconds
        self.thumbnailURL = thumbnailURL
    }
}

/// One watch-history row: the video plus the `feedback` token that removes it.
public struct YouTubeHistoryItem: Sendable, Hashable, Codable {
    public var video: YouTubeVideo
    /// Token behind the row's "Remove from watch history" menu item.
    /// Nil when the response didn't carry the overflow sheet.
    public var removeToken: String?

    public init(video: YouTubeVideo, removeToken: String? = nil) {
        self.video = video
        self.removeToken = removeToken
    }
}

/// One page of `FEhistory`.
public struct YouTubeHistoryPage: Sendable, Hashable, Codable {
    public var items: [YouTubeHistoryItem]
    public var continuation: String?

    public init(items: [YouTubeHistoryItem] = [], continuation: String? = nil) {
        self.items = items
        self.continuation = continuation
    }
}

/// Watch-page data from a `/next` call.
public struct YouTubeWatch: Sendable, Hashable, Codable {
    public var video: YouTubeVideo?
    public var related: [YouTubeVideo]
    public var chapters: [YouTubeChapter]
    /// Whether the signed-in account is subscribed to the video's channel.
    /// `nil` when the response has no subscribe button (signed out).
    public var isSubscribed: Bool?
    /// `get_transcript` params for the transcript panel.
    public var transcriptParams: String?
    /// Continuation token for the full comment section.
    public var commentsContinuation: String?
    /// Continuation token for more related rows.
    public var continuation: String?

    public init(
        video: YouTubeVideo? = nil,
        related: [YouTubeVideo] = [],
        chapters: [YouTubeChapter] = [],
        isSubscribed: Bool? = nil,
        transcriptParams: String? = nil,
        commentsContinuation: String? = nil,
        continuation: String? = nil
    ) {
        self.video = video
        self.related = related
        self.chapters = chapters
        self.isSubscribed = isSubscribed
        self.transcriptParams = transcriptParams
        self.commentsContinuation = commentsContinuation
        self.continuation = continuation
    }
}

/// One timed line of a transcript.
public struct YouTubeTranscriptSegment: Sendable, Hashable, Codable {
    public var text: String
    public var startMilliseconds: Int
    public var durationMilliseconds: Int?

    public init(text: String, startMilliseconds: Int, durationMilliseconds: Int? = nil) {
        self.text = text
        self.startMilliseconds = startMilliseconds
        self.durationMilliseconds = durationMilliseconds
    }
}

/// A caption track from a player response. Its `baseUrl` serves timedtext
/// (`&fmt=json3`) directly, without a PoToken.
public struct YouTubeCaptionTrack: Sendable, Hashable, Codable {
    public var languageCode: String?
    public var name: String?
    /// `asr` tracks are auto-generated.
    public var isAutoGenerated: Bool
    public var baseURL: String?

    public init(languageCode: String?, name: String?, isAutoGenerated: Bool, baseURL: String?) {
        self.languageCode = languageCode
        self.name = name
        self.isAutoGenerated = isAutoGenerated
        self.baseURL = baseURL
    }
}

/// Channel landing page: header, tabs and the first videos/playlists page.
public struct YouTubeChannelPage: Sendable, Hashable, Codable {
    public var channel: YouTubeChannel?
    public var bannerURL: String?
    public var tabs: [YouTubeChannelTab]
    public var videos: [YouTubeVideo]
    public var playlists: [YouTubePlaylist]
    public var continuation: String?

    public init(
        channel: YouTubeChannel? = nil,
        bannerURL: String? = nil,
        tabs: [YouTubeChannelTab] = [],
        videos: [YouTubeVideo] = [],
        playlists: [YouTubePlaylist] = [],
        continuation: String? = nil
    ) {
        self.channel = channel
        self.bannerURL = bannerURL
        self.tabs = tabs
        self.videos = videos
        self.playlists = playlists
        self.continuation = continuation
    }
}
