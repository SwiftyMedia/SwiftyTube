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
    static func playlistAccess(in json: [String: Any]) -> YouTubePlaylistAccess {
        var access = YouTubePlaylistAccess()
        if let contents = json["contents"] {
            walk(contents) { renderer, key in
                guard key == "playlistVideoListRenderer" else { return }
                access.isEditable = access.isEditable || renderer["isEditable"] as? Bool == true
                access.canReorder = access.canReorder || renderer["canReorder"] as? Bool == true
            }
        }
        guard let header = InnerTubeDecode.dict(
            at: ["header", "pageHeaderRenderer", "content", "pageHeaderViewModel"], in: json
        ) else { return access }

        // An empty playlist has no video list to say it's yours
        walk(header["actions"] ?? [:]) { _, key in
            if key == "deletePlaylistEndpoint" { access.isEditable = true }
        }
        let rows = InnerTubeDecode.array(at: ["metadata", "contentMetadataViewModel", "metadataRows"], in: header) ?? []
        let words = rows.flatMap { $0["metadataParts"] as? [[String: Any]] ?? [] }
            .compactMap { InnerTubeDecode.string(at: ["text", "content"], in: $0) }
        if access.isEditable {
            access.privacy = YouTubePlaylistPrivacy.allCases.first { privacy in
                words.contains { $0.caseInsensitiveCompare(privacy.title) == .orderedSame }
            }
        }
        access.description = InnerTubeDecode.string(
            at: ["description", "descriptionPreviewViewModel", "description", "content"], in: header
        ).flatMap { $0.isEmpty ? nil : $0 }

        guard let actions = header["actions"] else { return access }
        walk(actions) { renderer, key in
            guard key == "toggleButtonViewModel", access.isSaved == nil,
                  let onTap = InnerTubeDecode.dict(
                      at: ["defaultButtonViewModel", "buttonViewModel", "onTap", "innertubeCommand"], in: renderer
                  ),
                  InnerTubeDecode.dict(at: ["likeEndpoint", "target"], in: onTap)?["playlistId"] != nil
            else { return }
            access.isSaved = renderer["isToggled"] as? Bool ?? false
        }
        return access
    }

    /// Each listed video's `setVideoId`, its entry's id in the playlist, keyed by video id
    static func setVideoIds(in json: [String: Any]) -> [String: String] {
        var ids: [String: String] = [:]
        walk(json) { renderer, key in
            guard key == "playlistVideoRenderer",
                  let videoId = renderer["videoId"] as? String,
                  let setVideoId = renderer["setVideoId"] as? String, !setVideoId.isEmpty,
                  ids[videoId] == nil else { return }
            ids[videoId] = setVideoId
        }
        return ids
    }
}
