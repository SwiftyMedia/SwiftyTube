//
//  YouTubeWatchExtras.swift
//  SwiftyTube
//
//  Created by 686udjie on 21/12/2026.
//

import Foundation

/// The "most replayed" graph: how often each part of a video is watched, against its busiest part
public struct YouTubeHeatmap: Sendable, Hashable, Codable {
    public struct Marker: Sendable, Hashable, Codable {
        public var startSeconds: Double
        public var durationSeconds: Double
        /// 0...1
        public var intensity: Double

        public init(startSeconds: Double, durationSeconds: Double, intensity: Double) {
            self.startSeconds = startSeconds
            self.durationSeconds = durationSeconds
            self.intensity = intensity
        }
    }

    /// In order, covering the whole video
    public var markers: [Marker]
    /// Where YouTube puts its "Most replayed" label
    public var peakSeconds: [Double]

    public init(markers: [Marker], peakSeconds: [Double] = []) {
        self.markers = markers
        self.peakSeconds = peakSeconds
    }
}

/// One of a creator's "i" cards
public struct YouTubeInfoCard: Sendable, Hashable, Codable {
    public var target: YouTubeCreatorLink
    public var title: String
    public var subtitle: String?
    public var thumbnailURL: String?
    /// When the card is announced in the video; nil when it's only listed
    public var startSeconds: Double?
    /// How long the announcement stays up
    public var teaserSeconds: Double?

    public init(
        target: YouTubeCreatorLink,
        title: String,
        subtitle: String? = nil,
        thumbnailURL: String? = nil,
        startSeconds: Double? = nil,
        teaserSeconds: Double? = nil
    ) {
        self.target = target
        self.title = title
        self.subtitle = subtitle
        self.thumbnailURL = thumbnailURL
        self.startSeconds = startSeconds
        self.teaserSeconds = teaserSeconds
    }
}

/// The part of a video a youtube.com/clip link plays
public struct YouTubeClip: Sendable, Hashable, Codable {
    public var videoId: String
    public var startSeconds: Double
    public var endSeconds: Double
    /// The name its maker gave it
    public var title: String?

    public init(videoId: String, startSeconds: Double, endSeconds: Double, title: String? = nil) {
        self.videoId = videoId
        self.startSeconds = startSeconds
        self.endSeconds = endSeconds
        self.title = title
    }
}
