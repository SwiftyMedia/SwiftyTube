//
//  YouTubeMusicItems.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation

/// A song or video row, from a list row or a two-row card
public struct YouTubeMusicSong: Sendable, Hashable {
    public var videoId: String
    public var title: String
    public var artists: [ArtistCredit]
    public var album: String?
    public var albumId: String?
    /// Seconds; 0 when the row carries no length
    public var duration: Int
    public var thumbnailUrl: String?
    public var isExplicit: Bool
    /// Watch-endpoint playlist the row plays in
    public var playlistId: String?
    /// Compact view count from the subtitle ("1.2M views")
    public var viewCount: Int64?
    /// Bare release year from the subtitle
    public var year: Int?
    /// True when the subtitle starts with "Video"
    public var isVideo: Bool
    /// Watch-endpoint music type (`MUSIC_VIDEO_TYPE_ATV` for art-tracks)
    public var musicVideoType: String?
    /// Playlist entry id (`playlistSetVideoId`) that `playlist/edit` actions address
    public var setVideoId: String?

    public init(
        videoId: String,
        title: String,
        artists: [ArtistCredit] = [],
        album: String? = nil,
        albumId: String? = nil,
        duration: Int = 0,
        thumbnailUrl: String? = nil,
        isExplicit: Bool = false,
        playlistId: String? = nil,
        viewCount: Int64? = nil,
        year: Int? = nil,
        isVideo: Bool = false,
        musicVideoType: String? = nil,
        setVideoId: String? = nil
    ) {
        self.videoId = videoId
        self.title = title
        self.artists = artists
        self.album = album
        self.albumId = albumId
        self.duration = duration
        self.thumbnailUrl = thumbnailUrl
        self.isExplicit = isExplicit
        self.playlistId = playlistId
        self.viewCount = viewCount
        self.year = year
        self.isVideo = isVideo
        self.musicVideoType = musicVideoType
        self.setVideoId = setVideoId
    }
}

/// An album or audiobook card
public struct YouTubeMusicAlbum: Sendable, Hashable {
    public var browseId: String
    public var title: String
    public var artists: [ArtistCredit]
    public var year: Int?
    public var thumbnailUrl: String?
    public var playlistId: String?
    public var isExplicit: Bool

    public init(
        browseId: String,
        title: String,
        artists: [ArtistCredit] = [],
        year: Int? = nil,
        thumbnailUrl: String? = nil,
        playlistId: String? = nil,
        isExplicit: Bool = false
    ) {
        self.browseId = browseId
        self.title = title
        self.artists = artists
        self.year = year
        self.thumbnailUrl = thumbnailUrl
        self.playlistId = playlistId
        self.isExplicit = isExplicit
    }
}

/// An artist card
public struct YouTubeMusicArtist: Sendable, Hashable {
    public var browseId: String
    public var name: String
    public var thumbnailUrl: String?

    public init(browseId: String, name: String, thumbnailUrl: String? = nil) {
        self.browseId = browseId
        self.name = name
        self.thumbnailUrl = thumbnailUrl
    }
}

/// A playlist card
public struct YouTubeMusicPlaylist: Sendable, Hashable {
    /// Browse id, usually `VL`-prefixed
    public var browseId: String
    public var title: String
    /// First subtitle run, usually the owner
    public var author: String?
    public var thumbnailUrl: String?

    public init(browseId: String, title: String, author: String? = nil, thumbnailUrl: String? = nil) {
        self.browseId = browseId
        self.title = title
        self.author = author
        self.thumbnailUrl = thumbnailUrl
    }
}

/// A podcast show card
public struct YouTubeMusicPodcast: Sendable, Hashable {
    public var browseId: String
    public var title: String
    public var thumbnailUrl: String?

    public init(browseId: String, title: String, thumbnailUrl: String? = nil) {
        self.browseId = browseId
        self.title = title
        self.thumbnailUrl = thumbnailUrl
    }
}

/// A podcast episode, from a card, a list row or a multi-row episode row
public struct YouTubeMusicEpisode: Sendable, Hashable {
    public var videoId: String
    public var title: String
    /// Seconds; 0 when the row carries no length
    public var duration: Int
    public var thumbnailUrl: String?
    /// Publish date as shown ("4 hr ago", "Mar 3, 2026")
    public var publishDate: String?
    public var descriptionText: String?
    /// View or listen count as shown ("17K views")
    public var viewsText: String?

    public init(
        videoId: String,
        title: String,
        duration: Int = 0,
        thumbnailUrl: String? = nil,
        publishDate: String? = nil,
        descriptionText: String? = nil,
        viewsText: String? = nil
    ) {
        self.videoId = videoId
        self.title = title
        self.duration = duration
        self.thumbnailUrl = thumbnailUrl
        self.publishDate = publishDate
        self.descriptionText = descriptionText
        self.viewsText = viewsText
    }
}

/// One card or row of a YouTube Music shelf
public enum YouTubeMusicItem: Sendable, Hashable {
    case song(YouTubeMusicSong)
    case album(YouTubeMusicAlbum)
    case artist(YouTubeMusicArtist)
    case playlist(YouTubeMusicPlaylist)
    case podcast(YouTubeMusicPodcast)
    case episode(YouTubeMusicEpisode)
}
