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
    /// The row's "Not interested" action. Only recommendations carry one,
    /// and only for a signed-in account.
    public var notInterested: YouTubeFeedback?
    /// The row's "Don't recommend channel" action, on the same rows as `notInterested`
    public var dontRecommendChannel: YouTubeFeedback?
    /// When an upcoming stream or premiere starts; nil for anything else
    public var scheduledStart: Date?
    /// Watched share, 0...100, as YouTube's red bar shows; nil when unstarted or signed out
    public var watchedPercent: Int?
    /// The exact time, where the source gives one; YouTube's own rows only have `publishedTimeText`
    public var publishedAt: Date?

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
        isShort: Bool = false,
        notInterested: YouTubeFeedback? = nil,
        watchedPercent: Int? = nil,
        dontRecommendChannel: YouTubeFeedback? = nil,
        scheduledStart: Date? = nil,
        publishedAt: Date? = nil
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
        self.notInterested = notInterested
        self.watchedPercent = watchedPercent
        self.dontRecommendChannel = dontRecommendChannel
        self.scheduledStart = scheduledStart
        self.publishedAt = publishedAt
    }
}

/// A one-tap feedback action from a row's menu, such as "Not interested".
/// Send it with `InnerTubeClient.sendFeedback(_:undo:client:)`.
public struct YouTubeFeedback: Sendable, Hashable, Codable {
    public var token: String
    /// Takes the feedback back: the "Undo" on YouTube's "Video removed" notice.
    public var undoToken: String?

    public init(token: String, undoToken: String? = nil) {
        self.token = token
        self.undoToken = undoToken
    }
}

/// A further batch of a watch page's related videos.
public struct YouTubeRelatedPage: Sendable, Hashable {
    public var videos: [YouTubeVideo]
    /// The batch after this one; nil when YouTube has no more.
    public var continuation: String?

    public init(videos: [YouTubeVideo] = [], continuation: String? = nil) {
        self.videos = videos
        self.continuation = continuation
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
    /// The page in the order YouTube lays it out: channels, shelves and
    /// videos interleaved.
    public var items: [YouTubeSearchItem]
    /// Which correction YouTube made, with both queries.
    public var correction: YouTubeSearchCorrection?

    public init(
        videos: [YouTubeVideo] = [],
        channels: [YouTubeChannel] = [],
        playlists: [YouTubePlaylist] = [],
        estimatedResults: Int? = nil,
        continuation: String? = nil,
        correctedQuery: String? = nil,
        items: [YouTubeSearchItem] = [],
        correction: YouTubeSearchCorrection? = nil
    ) {
        self.videos = videos
        self.channels = channels
        self.playlists = playlists
        self.estimatedResults = estimatedResults
        self.continuation = continuation
        self.correctedQuery = correctedQuery
        self.items = items
        self.correction = correction
    }
}

/// One entry on a search results page.
public enum YouTubeSearchItem: Sendable, Hashable, Codable {
    case video(YouTubeVideo)
    case channel(YouTubeChannel)
    case playlist(YouTubePlaylist)
    /// A titled group: "Latest from …", "People also watched", a Shorts grid.
    case shelf(YouTubeShelf)
}

/// A spelling correction on a search page.
public struct YouTubeSearchCorrection: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, Hashable, Codable {
        /// Results are for the query as typed; YouTube suggests `correctedQuery`.
        case didYouMean
        /// Results are already for `correctedQuery`; searching `originalQuery`
        /// again needs `YouTubeSearchOptions.correctsSpelling == false`.
        case showingResultsFor
    }

    public var kind: Kind
    public var correctedQuery: String
    public var originalQuery: String?

    public init(kind: Kind, correctedQuery: String, originalQuery: String? = nil) {
        self.kind = kind
        self.correctedQuery = correctedQuery
        self.originalQuery = originalQuery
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
    /// Continuation token for more related rows. Load them with
    /// `InnerTubeClient.moreRelatedVideos(continuation:client:)`.
    public var continuation: String?
    /// Description, upload date, subscriber count and hashtags.
    /// `nil` when the response carried none of them.
    public var details: YouTubeVideoDetails?
    /// Live chat while broadcasting, chat replay once the stream has ended.
    public var liveChat: LiveChatSource?
    /// Why a live stream has no chat, as YouTube words it.
    public var chatUnavailableMessage: String?
    /// "1.2K" from the comments panel; nil when comments are off
    public var commentCountText: String?
    /// How often each part is replayed; nil on videos without enough views
    public var heatmap: YouTubeHeatmap?
    /// The creator's "i" cards
    public var infoCards: [YouTubeInfoCard]
    /// `abuseReportPanel` params for reporting the video
    public var reportParams: String?

    public init(
        video: YouTubeVideo? = nil,
        related: [YouTubeVideo] = [],
        chapters: [YouTubeChapter] = [],
        isSubscribed: Bool? = nil,
        transcriptParams: String? = nil,
        commentsContinuation: String? = nil,
        continuation: String? = nil,
        details: YouTubeVideoDetails? = nil,
        liveChat: LiveChatSource? = nil,
        chatUnavailableMessage: String? = nil,
        commentCountText: String? = nil,
        heatmap: YouTubeHeatmap? = nil,
        infoCards: [YouTubeInfoCard] = [],
        reportParams: String? = nil
    ) {
        self.video = video
        self.related = related
        self.chapters = chapters
        self.isSubscribed = isSubscribed
        self.transcriptParams = transcriptParams
        self.commentsContinuation = commentsContinuation
        self.continuation = continuation
        self.details = details
        self.liveChat = liveChat
        self.chatUnavailableMessage = chatUnavailableMessage
        self.commentCountText = commentCountText
        self.heatmap = heatmap
        self.infoCards = infoCards
        self.reportParams = reportParams
    }
}

/// The "more" section of a watch page: description text with its links,
/// plus the dates and counts shown around it.
public struct YouTubeVideoDetails: Sendable, Hashable, Codable {
    /// Plain description text, exactly as YouTube displays it (long URLs
    /// are shown shortened; their real target is in `descriptionLinks`).
    public var description: String
    /// Tappable ranges inside `description`.
    public var descriptionLinks: [YouTubeTextLink]
    /// Absolute upload date, e.g. "Oct 9, 2014" or "Premiered Oct 9, 2014".
    public var dateText: String?
    /// Relative upload date, e.g. "12 years ago".
    public var relativeDateText: String?
    /// Channel subscriber count, e.g. "285K subscribers".
    public var subscriberCountText: String?
    /// Hashtags shown above the title, e.g. "#swift".
    public var hashtags: [String]

    public init(
        description: String = "",
        descriptionLinks: [YouTubeTextLink] = [],
        dateText: String? = nil,
        relativeDateText: String? = nil,
        subscriberCountText: String? = nil,
        hashtags: [String] = []
    ) {
        self.description = description
        self.descriptionLinks = descriptionLinks
        self.dateText = dateText
        self.relativeDateText = relativeDateText
        self.subscriberCountText = subscriberCountText
        self.hashtags = hashtags
    }
}

/// A tappable range inside YouTube text (descriptions, comments).
public struct YouTubeTextLink: Sendable, Hashable, Codable {
    /// Start of the range in UTF-16 code units, as YouTube sends it.
    public var startIndex: Int
    /// Length of the range in UTF-16 code units.
    public var length: Int
    public var target: Target

    public enum Target: Sendable, Hashable, Codable {
        /// External link; YouTube's `/redirect?q=` wrapper is removed.
        case url(String)
        /// A video, optionally at a time. Description timestamps point at
        /// the current video with `startSeconds` set.
        case video(videoId: String, startSeconds: Int?)
        /// A channel, playlist or hashtag page.
        case browse(browseId: String, params: String?)
    }

    public init(startIndex: Int, length: Int, target: Target) {
        self.startIndex = startIndex
        self.length = length
        self.target = target
    }

    /// The link's range in `text`, or nil when the offsets don't fit it.
    public func range(in text: String) -> Range<String.Index>? {
        let utf16 = text.utf16
        guard startIndex >= 0, length > 0, startIndex + length <= utf16.count,
              let lower = utf16.index(utf16.startIndex, offsetBy: startIndex, limitedBy: utf16.endIndex),
              let upper = utf16.index(lower, offsetBy: length, limitedBy: utf16.endIndex),
              let start = lower.samePosition(in: text),
              let end = upper.samePosition(in: text) else { return nil }
        return start..<end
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
    /// The language YouTube translated it from; nil for the video's own tracks
    public var translatedFrom: String?

    public init(
        languageCode: String?, name: String?, isAutoGenerated: Bool, baseURL: String?, translatedFrom: String? = nil
    ) {
        self.languageCode = languageCode
        self.name = name
        self.isAutoGenerated = isAutoGenerated
        self.baseURL = baseURL
        self.translatedFrom = translatedFrom
    }

    /// This track translated by YouTube, which answers 429 when asked too often; nil without a web address
    public func translated(to language: YouTubeCaptionLanguage) -> YouTubeCaptionTrack? {
        guard let baseURL, baseURL.hasPrefix("http"), var components = URLComponents(string: baseURL) else { return nil }
        var items = (components.queryItems ?? []).filter { $0.name != "tlang" }
        items.append(URLQueryItem(name: "tlang", value: language.code))
        components.queryItems = items
        return YouTubeCaptionTrack(
            languageCode: language.code,
            name: language.name,
            isAutoGenerated: isAutoGenerated,
            baseURL: components.url?.absoluteString,
            translatedFrom: translatedFrom ?? languageCode
        )
    }
}

/// A language YouTube can translate a video's captions into
public struct YouTubeCaptionLanguage: Sendable, Hashable, Codable {
    public var code: String
    /// In the language of the request
    public var name: String

    public init(code: String, name: String) {
        self.code = code
        self.name = name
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
