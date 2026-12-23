//
//  YouTubeWatchParser.swift
//  SwiftyTube
//
//  Created by 686udjie on 17/10/2026.
//

import Foundation

/// Parsers for the `/next` watch response (related rows, chapters, transcript
/// params) and for `get_transcript`.
public enum YouTubeWatchParser: Sendable {
    /// Watch-page data for `videoId` from a `/next` response.
    public static func watch(in json: [String: Any], videoId: String) -> YouTubeWatch {
        let related = relatedVideos(in: json, excluding: videoId)
        return YouTubeWatch(
            video: currentVideo(in: json, videoId: videoId),
            related: related,
            chapters: chapters(in: json),
            isSubscribed: isSubscribed(in: json),
            transcriptParams: transcriptParams(in: json),
            commentsContinuation: commentsContinuation(in: json),
            continuation: relatedContinuation(in: json),
            details: details(in: json),
            liveChat: LiveChatParser.source(inNext: json),
            chatUnavailableMessage: LiveChatParser.unavailableMessage(inNext: json),
            commentCountText: commentCountText(in: json),
            heatmap: heatmap(in: json),
            infoCards: infoCards(in: json),
            reportParams: reportParams(in: json)
        )
    }

    /// "1.2K" from the comments panel's header; nil when comments are off
    static func commentCountText(in json: [String: Any]) -> String? {
        for panel in json["engagementPanels"] as? [[String: Any]] ?? [] {
            guard let section = panel["engagementPanelSectionListRenderer"] as? [String: Any],
                  section["panelIdentifier"] as? String == "engagement-panel-comments-section" else { continue }
            return InnerTubeDecode.runsTextTolerant(InnerTubeDecode.value(
                at: ["header", "engagementPanelTitleHeaderRenderer", "contextualInfo"],
                in: section
            ))
        }
        return nil
    }

    public static func isSubscribed(in json: [String: Any]) -> Bool? {
        // Prefer the owner’s subscribe button under the secondary info block.
        var ownerState: Bool?
        YouTubeFeedParser.walk(json) { renderer, key in
            guard ownerState == nil, key == "videoSecondaryInfoRenderer" else { return }
            guard let owner = InnerTubeDecode.dict(
                at: ["owner", "videoOwnerRenderer"], in: renderer
            ) else { return }
            if let button = InnerTubeDecode.dict(
                at: ["subscribeButton", "subscribeButtonRenderer"], in: owner
            ) {
                ownerState = button["subscribed"] as? Bool
            } else {
                ownerState = owner["subscribed"] as? Bool
            }
        }
        if let ownerState { return ownerState }

        // Some response shapes flatten the renderer; fall back to the first
        // subscribe button anywhere in the response.
        var fallbackState: Bool?
        YouTubeFeedParser.walk(json) { renderer, key in
            guard fallbackState == nil, key == "subscribeButtonRenderer" else { return }
            fallbackState = renderer["subscribed"] as? Bool
        }
        return fallbackState
    }

    /// Transcript segments from a `get_transcript` response. Handles both the
    /// `transcriptSegmentRenderer` and `transcriptCueRenderer` shapes.
    public static func transcript(in json: [String: Any]) -> [YouTubeTranscriptSegment] {
        var out: [YouTubeTranscriptSegment] = []
        YouTubeFeedParser.walk(json) { renderer, key in
            switch key {
            case "transcriptSegmentRenderer":
                let text = InnerTubeDecode.runsTextTolerant(renderer["snippet"]) ?? ""
                guard !text.isEmpty else { return }
                out.append(YouTubeTranscriptSegment(
                    text: text,
                    startMilliseconds: InnerTubeDecode.intFromStringOrInt(renderer["startMs"]) ?? 0,
                    durationMilliseconds: durationMs(from: renderer)
                ))
            case "transcriptCueRenderer":
                let text = InnerTubeDecode.runsTextTolerant(renderer["cue"]) ?? ""
                guard !text.isEmpty else { return }
                out.append(YouTubeTranscriptSegment(
                    text: text,
                    startMilliseconds: InnerTubeDecode.intFromStringOrInt(renderer["startOffsetMs"]) ?? 0,
                    durationMilliseconds: InnerTubeDecode.intFromStringOrInt(renderer["durationMs"])
                ))
            default:
                break
            }
        }
        return out
    }

    /// Caption tracks from a `/player` response. Fetch `baseURL + "&fmt=json3"`
    /// to get segments without a PoToken.
    public static func captionTracks(in json: [String: Any]) -> [YouTubeCaptionTrack] {
        guard let tracks = InnerTubeDecode.array(
            at: ["captions", "playerCaptionsTracklistRenderer", "captionTracks"], in: json
        ) else { return [] }
        return tracks.map { track in
            YouTubeCaptionTrack(
                languageCode: track["languageCode"] as? String,
                name: InnerTubeDecode.string(at: ["name", "simpleText"], in: track)
                    ?? InnerTubeDecode.runsTextTolerant(track["name"]),
                isAutoGenerated: (track["kind"] as? String) == "asr",
                baseURL: track["baseUrl"] as? String
            )
        }
    }

    /// Seek preview frames from a `/player` response; nil for live streams and videos without them
    public static func storyboard(in json: [String: Any]) -> YouTubeStoryboard? {
        InnerTubeDecode.string(at: ["storyboards", "playerStoryboardSpecRenderer", "spec"], in: json)
            .flatMap(YouTubeStoryboard.init(spec:))
    }

    /// Typed variant of `storyboard(in:)`, behind `PlayerResponse.storyboard`, so both read the spec in one place
    static func storyboard(from response: PlayerResponse) -> YouTubeStoryboard? {
        response.storyboards?.playerStoryboardSpecRenderer?.spec.flatMap(YouTubeStoryboard.init(spec:))
    }

    /// Typed variant from a decoded player response.
    public static func captionTracks(from response: PlayerResponse) -> [YouTubeCaptionTrack] {
        (response.captions?.playerCaptionsTracklistRenderer?.captionTracks ?? []).map { track in
            YouTubeCaptionTrack(
                languageCode: track.languageCode,
                name: track.name?.text,
                isAutoGenerated: track.isAutoGenerated,
                baseURL: track.baseUrl
            )
        }
    }

    // MARK: - Watch internals

    private static func durationMs(from renderer: [String: Any]) -> Int? {
        guard let end = InnerTubeDecode.intFromStringOrInt(renderer["endMs"]),
              let start = InnerTubeDecode.intFromStringOrInt(renderer["startMs"]) else { return nil }
        return max(end - start, 0)
    }

    static func currentVideo(in json: [String: Any], videoId: String) -> YouTubeVideo? {
        var title: String?
        var viewCount: String?
        var likeCount: String?
        var owner: [String: Any]?
        var isLive = false

        YouTubeFeedParser.walk(json) { renderer, key in
            switch key {
            case "videoPrimaryInfoRenderer":
                title = title ?? InnerTubeDecode.runsTextTolerant(renderer["title"])
                viewCount = viewCount ?? viewCountText(renderer)
                let counter = InnerTubeDecode.dict(at: ["viewCount", "videoViewCountRenderer"], in: renderer)
                isLive = isLive || (counter?["isLive"] as? Bool ?? false)
            case "videoSecondaryInfoRenderer":
                owner = owner ?? InnerTubeDecode.dict(at: ["owner", "videoOwnerRenderer"], in: renderer)
            case "segmentedLikeDislikeButtonViewModel":
                likeCount = likeCount ?? likeCountText(inSegmentedViewModel: renderer)
            case "segmentedLikeDislikeButtonRenderer":
                likeCount = likeCount ?? likeCountText(inSegmented: renderer)
            default:
                break
            }
        }

        guard title != nil || owner != nil else { return nil }
        let channelId = owner.flatMap { YouTubeFeedParser.channelIdFromNavigation($0) }
        return YouTubeVideo(
            videoId: videoId,
            title: title ?? "",
            channelTitle: owner.flatMap { InnerTubeDecode.runsTextTolerant($0["title"]) },
            channelId: channelId,
            durationSeconds: nil,
            thumbnailURL: nil,
            channelAvatarURL: owner.flatMap { InnerTubeDecode.thumbnailURLTolerant($0) },
            viewCountText: viewCount,
            publishedTimeText: nil,
            likeCountText: likeCount,
            isLive: isLive,
            isShort: false
        )
    }

    /// Like count ("19M") from a `segmentedLikeDislikeButtonViewModel`, the
    /// shape the watch page sends now: the like button's title. The button
    /// has a title for each state; when the signed-in viewer has liked the
    /// video, the liked one is what YouTube shows. A title without a digit
    /// ("Like") means the creator hides the count.
    private static func likeCountText(inSegmentedViewModel segmented: [String: Any]) -> String? {
        let like = InnerTubeDecode.dict(at: ["likeButtonViewModel", "likeButtonViewModel"], in: segmented)
        guard let like,
              let toggle = InnerTubeDecode.dict(at: ["toggleButtonViewModel", "toggleButtonViewModel"], in: like)
        else { return nil }
        let isLiked = InnerTubeDecode.string(at: ["likeStatusEntity", "likeStatus"], in: like) == "LIKE"
        let states = isLiked
            ? ["toggledButtonViewModel", "defaultButtonViewModel"]
            : ["defaultButtonViewModel", "toggledButtonViewModel"]
        for state in states {
            if let title = InnerTubeDecode.string(at: [state, "buttonViewModel", "title"], in: toggle),
               title.contains(where: \.isNumber) {
                return title
            }
        }
        return nil
    }

    /// Like count ("1.2K") from a `segmentedLikeDislikeButtonRenderer`. The
    /// like button lives under `likeButtonViewModel` (new) or `likeButton`
    /// (legacy); its `likeCount` runs text or accessibility label carries the
    /// count.
    private static func likeCountText(inSegmented segmented: [String: Any]) -> String? {
        for containerKey in ["likeButtonViewModel", "likeButton"] {
            guard let container = InnerTubeDecode.dict(at: [containerKey], in: segmented) else { continue }
            if let count = findLikeCount(container) { return count }
            var label: String?
            YouTubeFeedParser.walk(container) { renderer, key in
                guard label == nil, key == "toggleButtonRenderer" else { return }
                label = InnerTubeDecode.string(
                    at: ["defaultTextAccessibility", "accessibilityData", "label"], in: renderer
                ) ?? InnerTubeDecode.string(
                    at: ["accessibilityText", "accessibility", "label"], in: renderer
                )
            }
            if let label, let count = likeCount(fromLabel: label) { return count }
        }
        return nil
    }

    /// Depth-first search for a `likeCount` value (string or runs text).
    private static func findLikeCount(_ value: Any) -> String? {
        if let dict = value as? [String: Any] {
            if let count = dict["likeCount"] {
                if let text = count as? String, !text.isEmpty { return text }
                if let text = InnerTubeDecode.runsTextTolerant(count), !text.isEmpty { return text }
            }
            for child in dict.values {
                if let found = findLikeCount(child) { return found }
            }
        } else if let array = value as? [Any] {
            for element in array {
                if let found = findLikeCount(element) { return found }
            }
        }
        return nil
    }

    /// Extracts the count from labels like "1.2K likes" / "Like this video… 1.2K".
    private static func likeCount(fromLabel label: String) -> String? {
        guard let regex = try? NSRegularExpression(
            pattern: #"([\d][\d.,]*\s*[KMBkmb]?)\s+likes?\b"#
        ), let match = regex.firstMatch(
            in: label, range: NSRange(label.startIndex..., in: label)
        ), let range = Range(match.range(at: 1), in: label) else { return nil }
        return String(label[range]).replacingOccurrences(of: " ", with: "")
    }

    private static func viewCountText(_ renderer: [String: Any]) -> String? {
        let counter = InnerTubeDecode.dict(at: ["viewCount", "videoViewCountRenderer"], in: renderer)
        // Live streams send runs ("888", " watching now") instead of simpleText.
        let text = InnerTubeDecode.runsTextTolerant(counter?["viewCount"])
            ?? InnerTubeDecode.runsTextTolerant(counter?["shortViewCount"])
        return text?.isEmpty == false ? text : nil
    }

    static func relatedVideos(in json: [String: Any], excluding videoId: String) -> [YouTubeVideo] {
        let subtree = InnerTubeDecode.dict(
            at: ["contents", "twoColumnWatchNextResults", "secondaryResults", "secondaryResults"], in: json
        )
        let source = subtree ?? json
        return YouTubeFeedParser.videos(in: source).filter { $0.videoId != videoId }
    }

    /// Token for the next batch of related videos. Read from the related
    /// list only: the comments section has a continuation of its own.
    static func relatedContinuation(in json: [String: Any]) -> String? {
        InnerTubeDecode.dict(
            at: ["contents", "twoColumnWatchNextResults", "secondaryResults", "secondaryResults"], in: json
        ).flatMap(YouTubeFeedParser.continuation(in:))
    }

    /// A further batch of related videos: the `/next` continuation response
    /// appends them through `appendContinuationItemsAction`.
    public static func relatedPage(in json: [String: Any]) -> YouTubeRelatedPage {
        let endpoints = json["onResponseReceivedEndpoints"] as? [[String: Any]] ?? []
        let items = endpoints.flatMap {
            InnerTubeDecode.array(at: ["appendContinuationItemsAction", "continuationItems"], in: $0) ?? []
        }
        let container: [String: Any] = ["continuationItems": items]
        return YouTubeRelatedPage(
            videos: YouTubeFeedParser.videos(in: container),
            continuation: YouTubeFeedParser.continuation(in: container)
        )
    }

    static func chapters(in json: [String: Any]) -> [YouTubeChapter] {
        var out: [YouTubeChapter] = []
        YouTubeFeedParser.walk(json) { renderer, key in
            guard key == "chapterRenderer" else { return }
            let title = InnerTubeDecode.runsTextTolerant(renderer["title"])
                ?? InnerTubeDecode.string(at: ["title", "simpleText"], in: renderer)
                ?? ""
            guard !title.isEmpty else { return }
            let startMs = InnerTubeDecode.intFromStringOrInt(renderer["timeRangeStartMillis"]) ?? 0
            out.append(YouTubeChapter(
                title: title,
                startSeconds: startMs / 1000,
                thumbnailURL: InnerTubeDecode.thumbnailURLTolerant(renderer)
            ))
        }
        return out
    }

    static func transcriptParams(in json: [String: Any]) -> String? {
        var params: String?
        YouTubeFeedParser.walk(json) { renderer, key in
            guard params == nil, key == "getTranscriptEndpoint" else { return }
            params = renderer["params"] as? String
        }
        return params
    }

    /// The comments section under the video comes first: its page's header
    /// has the count and the Top/Newest menu. The comments engagement panel
    /// has a second "comment-item-section" whose page has neither, and a
    /// plain walk reached one or the other depending on dictionary order.
    static func commentsContinuation(in json: [String: Any]) -> String? {
        CommentsParser.findInitialCommentsToken(in: json)
    }
}
