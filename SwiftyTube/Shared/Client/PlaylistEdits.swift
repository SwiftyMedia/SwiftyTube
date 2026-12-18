//
//  PlaylistEdits.swift
//  SwiftyTube
//
//  Created by 686udjie on 03/10/2026.
//

import Foundation

/// `browse/edit_playlist` action dicts. Both apps edit playlists.
public enum PlaylistEditAction: Sendable {
    case addVideo(videoId: String, setVideoId: String? = nil)
    case removeVideo(setVideoId: String)
    case renamePlaylist(name: String)
    case setDescription(String)
    case setPrivacy(YouTubePlaylistPrivacy)
    /// Move a song so it sits directly after `predecessorSetVideoId`.
    /// Pass nil to move it to the top of the playlist.
    case moveVideoAfter(setVideoId: String, predecessorSetVideoId: String? = nil)
    /// Move a song so it sits directly before `successorSetVideoId`.
    /// Omit the successor to move it to the end of the playlist.
    case moveVideoBefore(setVideoId: String, successorSetVideoId: String? = nil)
    /// Add every song of another playlist in one edit; bare or `VL…` id
    case addPlaylist(playlistId: String)
    /// Make an uploaded image the cover; the blob id comes from the cover upload
    case setCustomThumbnail(encryptedBlobId: String)
    /// Back to YouTube Music's own cover
    case removeCustomThumbnail

    public var dictionary: [String: Any] {
        switch self {
        case .addVideo(let videoId, let setVideoId):
            var action: [String: Any] = [
                "action": "ACTION_ADD_VIDEO",
                "addedVideoId": videoId
            ]
            if let setVideoId {
                action["setVideoId"] = setVideoId
            }
            return action
        case .removeVideo(let setVideoId):
            return [
                "action": "ACTION_REMOVE_VIDEO",
                "setVideoId": setVideoId
            ]
        case .renamePlaylist(let name):
            return [
                "action": "ACTION_SET_PLAYLIST_NAME",
                "playlistName": name
            ]
        case .setDescription(let description):
            return [
                "action": "ACTION_SET_PLAYLIST_DESCRIPTION",
                "playlistDescription": description
            ]
        case .setPrivacy(let privacy):
            return [
                "action": "ACTION_SET_PLAYLIST_PRIVACY",
                "playlistPrivacy": privacy.rawValue
            ]
        case .moveVideoAfter(let setVideoId, let predecessor):
            var action: [String: Any] = [
                "action": "ACTION_MOVE_VIDEO_AFTER",
                "setVideoId": setVideoId
            ]
            if let predecessor {
                action["movedSetVideoIdPredecessor"] = predecessor
            }
            return action
        case .moveVideoBefore(let setVideoId, let successor):
            var action: [String: Any] = [
                "action": "ACTION_MOVE_VIDEO_BEFORE",
                "setVideoId": setVideoId
            ]
            if let successor {
                action["movedSetVideoIdSuccessor"] = successor
            }
            return action
        case .addPlaylist(let playlistId):
            return [
                "action": "ACTION_ADD_PLAYLIST",
                "addedFullListId": LibraryBrowseParser.normalizePlaylistId(playlistId)
            ]
        case .setCustomThumbnail(let encryptedBlobId):
            return [
                "action": "ACTION_SET_CUSTOM_THUMBNAIL",
                "addedCustomThumbnail": [
                    "imageKey": Self.customThumbnailKey,
                    "playlistScottyEncryptedBlobId": encryptedBlobId
                ]
            ]
        case .removeCustomThumbnail:
            return [
                "action": "ACTION_REMOVE_CUSTOM_THUMBNAIL",
                "deletedCustomThumbnail": Self.customThumbnailKey
            ]
        }
    }

    /// The cover slot both thumbnail actions name; edit_playlist refuses them without it
    private static let customThumbnailKey: [String: String] = [
        "type": "PLAYLIST_IMAGE_TYPE_CUSTOM_THUMBNAIL",
        "name": "studio_square_thumbnail"
    ]

    public static func dictionaries(_ actions: [PlaylistEditAction]) -> [[String: Any]] {
        actions.map { $0.dictionary }
    }

    /// Playlist id from a `playlist/create` response (`playlistId` or nested).
    public static func extractPlaylistId(from json: [String: Any]) -> String? {
        if let playlistId = json["playlistId"] as? String { return playlistId }
        if let response = json["response"] as? [String: Any],
           let playlistId = response["playlistId"] as? String { return playlistId }
        return nil
    }
}

/// Apply → remote → rollback + rethrow.
public enum OptimisticMutation: Sendable {
    public static func attemptingRemote(
        _ remote: () async throws -> Void,
        rollback: () async -> Void
    ) async throws {
        do {
            try await remote()
        } catch {
            await rollback()
            throw error
        }
    }
}
