//
//  YouTubePlaylistAccess.swift
//  SwiftyTube
//
//  Created by 686udjie on 12/12/2026.
//

import Foundation

/// Who can see a playlist, as `ACTION_SET_PLAYLIST_PRIVACY` names it
public enum YouTubePlaylistPrivacy: String, CaseIterable, Sendable {
    case `public` = "PUBLIC"
    case unlisted = "UNLISTED"
    case `private` = "PRIVATE"

    /// The word YouTube's page header shows for it
    public var title: String {
        switch self {
        case .public: "Public"
        case .unlisted: "Unlisted"
        case .private: "Private"
        }
    }
}

/// What a playlist page (`VL…` browse) lets the signed-in viewer do with it
public struct YouTubePlaylistAccess: Sendable, Equatable {
    /// The viewer's own playlist: renamed, reordered, trimmed and deleted from its page
    public var isEditable = false
    public var canReorder = false
    /// Read from the header on the viewer's own playlists
    public var privacy: YouTubePlaylistPrivacy?
    /// Someone else's playlist with a Save button: whether it's in the viewer's library; nil without one
    public var isSaved: Bool?
    public var description: String?

    public init(
        isEditable: Bool = false,
        canReorder: Bool = false,
        privacy: YouTubePlaylistPrivacy? = nil,
        isSaved: Bool? = nil,
        description: String? = nil
    ) {
        self.isEditable = isEditable
        self.canReorder = canReorder
        self.privacy = privacy
        self.isSaved = isSaved
        self.description = description
    }
}

public extension YouTubeFeedParser {
    /// Ownership from the video list's `isEditable`/`canReorder` or, when it's empty, the header's Delete; privacy and description from the header, saved state from its Save toggle
    static func playlistAccess(in page: JSONNode) -> YouTubePlaylistAccess {
        var access = YouTubePlaylistAccess()
        page["contents"]?.forEach(["playlistVideoListRenderer"]) { list, _ in
            access.isEditable = access.isEditable || list["isEditable"]?.bool == true
            access.canReorder = access.canReorder || list["canReorder"]?.bool == true
            return true
        }
        guard let header = page.at("header", "pageHeaderRenderer", "content", "pageHeaderViewModel") else { return access }

        // An empty playlist has no video list to say it's yours
        if header["actions"]?.contains("deletePlaylistEndpoint") == true { access.isEditable = true }
        if access.isEditable {
            let words = header.at("metadata", "contentMetadataViewModel", "metadataRows").elements
                .flatMap { $0["metadataParts"].elements }.compactMap { $0.at("text", "content")?.string }
            access.privacy = YouTubePlaylistPrivacy.allCases.first { privacy in
                words.contains { $0.caseInsensitiveCompare(privacy.title) == .orderedSame }
            }
        }
        access.description = header.at("description", "descriptionPreviewViewModel", "description", "content")?
            .string.flatMap { $0.isEmpty ? nil : $0 }
        access.isSaved = header["actions"]?.first("toggleButtonViewModel") {
            $0.at("defaultButtonViewModel", "buttonViewModel", "onTap", "innertubeCommand", "likeEndpoint", "target", "playlistId") != nil
        }.map { $0["isToggled"]?.bool ?? false }
        return access
    }

    /// Each listed video's `setVideoId`, its entry's id in the playlist, keyed by video id
    static func setVideoIds(in page: JSONNode) -> [String: String] {
        var ids: [String: String] = [:]
        page.forEach(["playlistVideoRenderer"]) { row, _ in
            if let videoId = row["videoId"]?.string, ids[videoId] == nil,
               let setVideoId = row["setVideoId"]?.string, !setVideoId.isEmpty { ids[videoId] = setVideoId }
            return true
        }
        return ids
    }
}
