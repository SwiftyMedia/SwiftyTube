//
//  YouTubeMusicPageModels.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation

/// A home filter chip ("Relax", "Workout") and the browse params it applies
public struct YouTubeMusicChip: Sendable, Hashable {
    public var title: String
    public var params: String?

    public init(title: String, params: String? = nil) {
        self.title = title
        self.params = params
    }
}

/// A titled carousel shelf
public struct YouTubeMusicSection: Sendable, Hashable {
    public var title: String
    public var items: [YouTubeMusicItem]

    public init(title: String, items: [YouTubeMusicItem]) {
        self.title = title
        self.items = items
    }
}

/// One page of `FEmusic_home`; continuation pages carry no chips
public struct YouTubeMusicHomePage: Sendable, Hashable {
    public var chips: [YouTubeMusicChip]
    public var sections: [YouTubeMusicSection]
    public var continuation: String?

    public init(chips: [YouTubeMusicChip] = [], sections: [YouTubeMusicSection] = [], continuation: String? = nil) {
        self.chips = chips
        self.sections = sections
        self.continuation = continuation
    }
}

/// A mood or genre tile that opens `FEmusic_moods_and_genres_category`
public struct YouTubeMusicMood: Sendable, Hashable {
    public var title: String
    public var params: String?

    public init(title: String, params: String? = nil) {
        self.title = title
        self.params = params
    }
}

/// One shelf of `FEmusic_explore` or a mood category page
public struct YouTubeMusicExploreSection: Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        /// Vertical song and video rows
        case rows
        /// Horizontal two-row cards
        case cards
        /// Mood and genre tiles
        case moods
    }

    public var title: String
    public var kind: Kind
    public var items: [YouTubeMusicItem]
    public var moods: [YouTubeMusicMood]

    public init(title: String, kind: Kind, items: [YouTubeMusicItem] = [], moods: [YouTubeMusicMood] = []) {
        self.title = title
        self.kind = kind
        self.items = items
        self.moods = moods
    }
}

/// An album page: header metadata plus its tracks
public struct YouTubeMusicAlbumPage: Sendable, Hashable {
    /// Nil when no header carried a title
    public var title: String?
    public var artists: [ArtistCredit]
    public var year: Int?
    /// Header track count, else the number of parsed tracks
    public var songCount: Int
    /// Header length in seconds; 0 when absent
    public var duration: Int
    public var thumbnailUrl: String?
    /// Playlist that plays the album
    public var playlistId: String?
    public var songs: [YouTubeMusicSong]

    public init(
        title: String? = nil,
        artists: [ArtistCredit] = [],
        year: Int? = nil,
        songCount: Int = 0,
        duration: Int = 0,
        thumbnailUrl: String? = nil,
        playlistId: String? = nil,
        songs: [YouTubeMusicSong] = []
    ) {
        self.title = title
        self.artists = artists
        self.year = year
        self.songCount = songCount
        self.duration = duration
        self.thumbnailUrl = thumbnailUrl
        self.playlistId = playlistId
        self.songs = songs
    }
}

/// A playlist page: header metadata plus the tracks of every page
public struct YouTubeMusicPlaylistPage: Sendable, Hashable {
    /// Nil when no header carried a title
    public var title: String?
    public var authorName: String?
    public var authorBrowseId: String?
    public var authorAvatarUrl: String?
    public var descriptionText: String?
    /// Header track count, else the number of parsed tracks
    public var songCount: Int
    /// Summed track lengths in seconds, else the header length
    public var duration: Int
    public var thumbnailUrl: String?
    public var songs: [YouTubeMusicSong]
    /// True when the page served the editable header, sent only for the signed-in account's own playlists
    public var isEditable: Bool

    public init(
        title: String? = nil,
        authorName: String? = nil,
        authorBrowseId: String? = nil,
        authorAvatarUrl: String? = nil,
        descriptionText: String? = nil,
        songCount: Int = 0,
        duration: Int = 0,
        thumbnailUrl: String? = nil,
        songs: [YouTubeMusicSong] = [],
        isEditable: Bool = false
    ) {
        self.title = title
        self.authorName = authorName
        self.authorBrowseId = authorBrowseId
        self.authorAvatarUrl = authorAvatarUrl
        self.descriptionText = descriptionText
        self.songCount = songCount
        self.duration = duration
        self.thumbnailUrl = thumbnailUrl
        self.songs = songs
        self.isEditable = isEditable
    }
}

/// A podcast show page: header metadata plus its episodes
public struct YouTubeMusicPodcastPage: Sendable, Hashable {
    /// Nil when no header carried a title
    public var title: String?
    public var author: String?
    public var descriptionText: String?
    public var thumbnailUrl: String?
    /// Subscribed state from the header buttons
    public var isSubscribed: Bool
    public var episodes: [YouTubeMusicEpisode]
    /// Token for the next page of episodes, nil on the last page
    public var continuation: String?

    public init(
        title: String? = nil,
        author: String? = nil,
        descriptionText: String? = nil,
        thumbnailUrl: String? = nil,
        isSubscribed: Bool = false,
        episodes: [YouTubeMusicEpisode] = [],
        continuation: String? = nil
    ) {
        self.title = title
        self.author = author
        self.descriptionText = descriptionText
        self.thumbnailUrl = thumbnailUrl
        self.isSubscribed = isSubscribed
        self.episodes = episodes
        self.continuation = continuation
    }
}
