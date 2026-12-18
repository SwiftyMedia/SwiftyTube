//
//  InnerTubeClient+PlaylistCover.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation

// Custom covers for the account's own playlists
public extension InnerTubeClient {
    /// Uploads a JPEG or PNG and makes it the cover of the account's own playlist (bare or `VL…` id)
    func setPlaylistCover(playlistId: String, imageData: Data) async throws {
        // Covers go through the same signed-in upload service as songs
        guard canManageUploads else { throw PlaylistCoverError.signInRequired }
        guard !imageData.isEmpty else { throw PlaylistCoverError.emptyImage }

        let start = RequestBuilder.buildCoverUploadStartRequest(config: config, auth: auth, byteCount: imageData.count)
        let (_, startResponse) = try await session.data(for: start)
        absorbRotatedCookies(for: start)
        let started = startResponse as? HTTPURLResponse
        guard let started, (200 ... 299).contains(started.statusCode) else {
            let status = started?.statusCode ?? 0
            SwiftyTubeLog.error("[PlaylistCover] start failed status=\(status)")
            throw PlaylistCoverError.httpError(status)
        }
        guard let uploadId = started.value(forHTTPHeaderField: "X-Goog-Upload-Id")
            ?? started.value(forHTTPHeaderField: "X-GUploader-UploadID"), !uploadId.isEmpty else {
            throw PlaylistCoverError.missingUploadId
        }

        let upload = RequestBuilder.buildCoverUploadRequest(uploadId: uploadId, imageData: imageData, config: config, auth: auth)
        let (data, response) = try await session.data(for: upload)
        absorbRotatedCookies(for: upload)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200 ... 299).contains(status) else {
            SwiftyTubeLog.error("[PlaylistCover] upload failed status=\(status)")
            throw PlaylistCoverError.httpError(status)
        }
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let blobId = json?["encryptedBlobId"] as? String, !blobId.isEmpty else {
            throw PlaylistCoverError.missingBlobId
        }

        try await applyCoverEdit(.setCustomThumbnail(encryptedBlobId: blobId), playlistId: playlistId)
    }

    /// Takes the custom cover off the playlist, back to YouTube Music's own
    func removePlaylistCover(playlistId: String) async throws {
        guard canManageUploads else { throw PlaylistCoverError.signInRequired }
        try await applyCoverEdit(.removeCustomThumbnail, playlistId: playlistId)
    }
}

extension InnerTubeClient {
    /// Sends one cover action; edit_playlist can answer 200 and still turn the edit down
    private func applyCoverEdit(_ action: PlaylistEditAction, playlistId: String) async throws {
        let reply: [String: Any]
        do {
            reply = try await editPlaylist(
                playlistId: LibraryBrowseParser.normalizePlaylistId(playlistId),
                actions: PlaylistEditAction.dictionaries([action]),
                client: .webRemix
            )
        } catch InnerTubeError.httpError(let status, let data) {
            let message = Self.serverMessage(in: data)
            SwiftyTubeLog.error("[PlaylistCover] edit_playlist status=\(status) message=\(message ?? "-")")
            throw PlaylistCoverError.refused(message)
        }
        guard reply["status"] as? String == "STATUS_SUCCEEDED" else {
            SwiftyTubeLog.error("[PlaylistCover] edit_playlist status=\(reply["status"] as? String ?? "-")")
            throw PlaylistCoverError.refused(nil)
        }
    }

    /// The `error.message` of a Google API error body
    private static func serverMessage(in data: Data) -> String? {
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return (json?["error"] as? [String: Any])?["message"] as? String
    }
}

/// Why a playlist cover couldn't be set
public enum PlaylistCoverError: Error, LocalizedError, Sendable, Equatable {
    case signInRequired
    case emptyImage
    /// The upload session came back without an id
    case missingUploadId
    /// The upload came back without the image's blob id
    case missingBlobId
    /// The image uploaded but the playlist edit was turned down, with YouTube's reason when given
    case refused(String?)
    case httpError(Int)

    public var errorDescription: String? {
        switch self {
        case .signInRequired: "Sign in to change playlist covers"
        case .emptyImage: "The image is empty"
        case .missingUploadId, .missingBlobId: "YouTube Music didn't accept the image"
        case .refused(let message): message.map { "YouTube Music refused the cover: \($0)" } ?? "YouTube Music refused the cover"
        case .httpError(let status): "Cover upload failed (HTTP \(status))"
        }
    }
}

// MARK: - Requests

extension RequestBuilder {
    static let playlistCoverUploadURL = URL(string: "https://music.youtube.com/playlist_image_upload/playlist_custom_thumbnail")!

    /// Starts a resumable upload session for a playlist cover
    static func buildCoverUploadStartRequest(config: SwiftyTubeConfig, auth: AuthState, byteCount: Int) -> URLRequest {
        var request = URLRequest(url: playlistCoverUploadURL)
        request.httpMethod = "POST"
        applyUploadHeaders(to: &request, config: config, auth: auth)
        request.setValue("start", forHTTPHeaderField: "X-Goog-Upload-Command")
        request.setValue("resumable", forHTTPHeaderField: "X-Goog-Upload-Protocol")
        request.setValue("\(byteCount)", forHTTPHeaderField: "X-Goog-Upload-Header-Content-Length")
        return request
    }

    /// Sends the image and closes the session
    static func buildCoverUploadRequest(uploadId: String, imageData: Data, config: SwiftyTubeConfig, auth: AuthState) -> URLRequest {
        var components = URLComponents(url: playlistCoverUploadURL, resolvingAgainstBaseURL: false)
        components?.percentEncodedQueryItems = [
            URLQueryItem(name: "upload_id", value: formEncoded(uploadId)),
            URLQueryItem(name: "upload_protocol", value: "resumable")
        ]
        var request = URLRequest(url: components?.url ?? playlistCoverUploadURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        applyUploadHeaders(to: &request, config: config, auth: auth)
        request.setValue("upload, finalize", forHTTPHeaderField: "X-Goog-Upload-Command")
        request.setValue("0", forHTTPHeaderField: "X-Goog-Upload-Offset")
        request.httpBody = imageData
        return request
    }
}
