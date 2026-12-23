//
//  YouTubeEndScreen.swift
//  SwiftyTube
//
//  Created by 686udjie on 21/12/2026.
//

import Foundation

/// Where a creator's end screen element or card leads
public enum YouTubeCreatorLink: Sendable, Hashable, Codable {
    case video(id: String)
    /// `videoId` is the one it starts with, when the link names one
    case playlist(id: String, videoId: String? = nil)
    case channel(id: String)
    case link(url: String)
}

/// A video, channel, playlist or link a creator puts over the last seconds of a video
public struct YouTubeEndScreenElement: Sendable, Hashable, Identifiable {
    public var id: String
    public var target: YouTubeCreatorLink
    public var title: String
    /// Views, subscribers or the playlist's owner
    public var subtitle: String?
    public var thumbnailURL: String?
    /// "12:00" on a video, "43 videos" on a playlist
    public var badge: String?
    /// Position and width as fractions of the picture
    public var left: Double
    public var top: Double
    public var width: Double
    /// Width over height
    public var aspectRatio: Double
    public var startSeconds: Double
    public var endSeconds: Double

    public init(
        id: String,
        target: YouTubeCreatorLink,
        title: String,
        subtitle: String? = nil,
        thumbnailURL: String? = nil,
        badge: String? = nil,
        left: Double,
        top: Double,
        width: Double,
        aspectRatio: Double,
        startSeconds: Double,
        endSeconds: Double
    ) {
        self.id = id
        self.target = target
        self.title = title
        self.subtitle = subtitle
        self.thumbnailURL = thumbnailURL
        self.badge = badge
        self.left = left
        self.top = top
        self.width = width
        self.aspectRatio = aspectRatio
        self.startSeconds = startSeconds
        self.endSeconds = endSeconds
    }
}

/// `endscreen` in a `/player` response; anything unexpected decodes as an element left out, never as a failure
public struct PlayerEndscreen: Decodable, Sendable {
    public let elements: [YouTubeEndScreenElement]

    private enum CodingKeys: String, CodingKey {
        case endscreenRenderer
    }

    private struct Renderer: Decodable {
        let elements: [Element]?
    }

    private struct Element: Decodable {
        let endscreenElementRenderer: ElementRenderer?

        enum CodingKeys: String, CodingKey {
            case endscreenElementRenderer
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            endscreenElementRenderer = try? container.decodeIfPresent(ElementRenderer.self, forKey: .endscreenElementRenderer)
        }
    }

    private struct ElementRenderer: Decodable {
        let id: String?
        let image: ThumbnailInfo?
        let left: Double?
        let top: Double?
        let width: Double?
        let aspectRatio: Double?
        let startMs: String?
        let endMs: String?
        let title: TextRun?
        let metadata: TextRun?
        let playlistLength: TextRun?
        let thumbnailOverlays: [Overlay]?
        let endpoint: Endpoint?
    }

    private struct Overlay: Decodable {
        let thumbnailOverlayTimeStatusRenderer: TimeStatus?

        struct TimeStatus: Decodable {
            let text: TextRun?
        }
    }

    private struct Endpoint: Decodable {
        let watchEndpoint: Watch?
        let browseEndpoint: Browse?
        let urlEndpoint: Link?

        struct Watch: Decodable {
            let videoId: String?
            let playlistId: String?
        }

        struct Browse: Decodable {
            let browseId: String?
        }

        struct Link: Decodable {
            let url: String?
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try? decoder.container(keyedBy: CodingKeys.self)
        let renderer = try? container?.decodeIfPresent(Renderer.self, forKey: .endscreenRenderer)
        elements = (renderer?.elements ?? []).compactMap(\.endscreenElementRenderer).enumerated().compactMap {
            Self.element($0.element, index: $0.offset)
        }
    }

    private static func element(_ renderer: ElementRenderer, index: Int) -> YouTubeEndScreenElement? {
        guard let target = target(of: renderer.endpoint),
              let left = renderer.left, let top = renderer.top,
              let width = renderer.width, width > 0,
              let start = renderer.startMs.flatMap(Double.init),
              let end = renderer.endMs.flatMap(Double.init), end > start else { return nil }
        return YouTubeEndScreenElement(
            id: renderer.id ?? String(index),
            target: target,
            title: renderer.title?.text ?? "",
            subtitle: renderer.metadata?.text,
            thumbnailURL: renderer.image?.thumbnails?.last?.url.map { $0.hasPrefix("//") ? "https:" + $0 : $0 },
            badge: renderer.playlistLength?.text
                ?? renderer.thumbnailOverlays?.lazy.compactMap { $0.thumbnailOverlayTimeStatusRenderer?.text?.text }.first,
            left: left,
            top: top,
            width: width,
            aspectRatio: renderer.aspectRatio.flatMap { $0 > 0 ? $0 : nil } ?? 16 / 9,
            startSeconds: start / 1000,
            endSeconds: end / 1000
        )
    }

    private static func target(of endpoint: Endpoint?) -> YouTubeCreatorLink? {
        if let watch = endpoint?.watchEndpoint {
            if let playlistId = watch.playlistId { return .playlist(id: playlistId, videoId: watch.videoId) }
            return watch.videoId.map { .video(id: $0) }
        }
        if let browseId = endpoint?.browseEndpoint?.browseId, browseId.hasPrefix("UC") { return .channel(id: browseId) }
        return endpoint?.urlEndpoint?.url.flatMap(YouTubeWatchParser.webLink).map { .link(url: $0) }
    }
}

/// An upcoming stream or premiere, and the button that asks YouTube to notify you when it starts
public struct YouTubeUpcomingEvent: Sendable, Hashable {
    public var startTime: Date?
    public var isReminderSet: Bool
    /// `setUpcomingReminder` params; nil when the video has no such button
    public var addParams: String?
    public var removeParams: String?

    public init(startTime: Date? = nil, isReminderSet: Bool = false, addParams: String? = nil, removeParams: String? = nil) {
        self.startTime = startTime
        self.isReminderSet = isReminderSet
        self.addParams = addParams
        self.removeParams = removeParams
    }
}

/// A button on an upcoming stream's slate
struct SlateButton: Decodable, Sendable {
    let toggleButtonRenderer: Toggle?

    struct Toggle: Decodable, Sendable {
        let isToggled: Bool?
        let defaultServiceEndpoint: Endpoint?
        let toggledServiceEndpoint: Endpoint?
    }

    struct Endpoint: Decodable, Sendable {
        let addUpcomingEventReminderEndpoint: Params?
        let removeUpcomingEventReminderEndpoint: Params?
    }

    struct Params: Decodable, Sendable {
        let params: String?
    }
}

public extension PlayabilityStatus {
    /// Set while a live stream or premiere hasn't started
    var upcomingEvent: YouTubeUpcomingEvent? {
        guard let slate = liveStreamability?.liveStreamabilityRenderer?.offlineSlate?.liveStreamOfflineSlateRenderer
        else { return nil }
        let toggle = slate.actionButtons?.lazy
            .compactMap(\.toggleButtonRenderer)
            .first { $0.defaultServiceEndpoint?.addUpcomingEventReminderEndpoint != nil }
        return YouTubeUpcomingEvent(
            startTime: scheduledStartTime,
            isReminderSet: toggle?.isToggled ?? false,
            addParams: toggle?.defaultServiceEndpoint?.addUpcomingEventReminderEndpoint?.params,
            removeParams: toggle?.toggledServiceEndpoint?.removeUpcomingEventReminderEndpoint?.params
        )
    }
}
