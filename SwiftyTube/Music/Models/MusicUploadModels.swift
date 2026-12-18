//
//  MusicUploadModels.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation

/// A song the account uploaded to YouTube Music
public struct UploadedSong: Sendable, Hashable {
    public var videoId: String
    /// Id for `deleteUpload(entityId:)`; nil when the row carries no delete command
    public var entityId: String?
    public var title: String
    public var artists: [String]
    public var album: String?
    public var duration: Int
    public var thumbnailUrl: String?

    public init(videoId: String, entityId: String?, title: String, artists: [String], album: String?, duration: Int, thumbnailUrl: String?) {
        self.videoId = videoId
        self.entityId = entityId
        self.title = title
        self.artists = artists
        self.album = album
        self.duration = duration
        self.thumbnailUrl = thumbnailUrl
    }
}

/// Why an upload was refused, before or after it was sent
public enum MusicUploadError: Error, LocalizedError, Sendable, Equatable {
    /// Uploads need a signed-in session
    case signInRequired
    /// YouTube Music takes mp3, m4a, wma, flac, ogg and opus
    case unsupportedFileType(String)
    case emptyFile
    /// Files must be under 300 MiB
    case fileTooLarge(Int64)
    case fileUnreadable
    /// The account already has this file (HTTP 409)
    case alreadyUploaded
    /// The start request came back without `X-Goog-Upload-URL`
    case missingUploadURL
    /// The upload URL pointed somewhere other than upload.youtube.com
    case invalidUploadURL
    case httpError(Int)

    public var errorDescription: String? {
        switch self {
        case .signInRequired:
            return "Sign in to upload music"
        case .unsupportedFileType(let ext):
            return ext.isEmpty ? "Unsupported file type" : "Unsupported file type: .\(ext)"
        case .emptyFile:
            return "The file is empty"
        case .fileTooLarge:
            return "The file is 300 MB or larger"
        case .fileUnreadable:
            return "The file can't be read"
        case .alreadyUploaded:
            return "This file is already in your uploads"
        case .missingUploadURL, .invalidUploadURL:
            return "YouTube Music didn't accept the upload"
        case .httpError(let status):
            return "Upload failed (HTTP \(status))"
        }
    }
}

/// Browse id, playback type and limits for YouTube Music uploads
public enum MusicUploads: Sendable {
    public static let songsBrowseId = "FEmusic_library_privately_owned_tracks"
    /// `musicVideoType` of an uploaded track
    public static let musicVideoType = "MUSIC_VIDEO_TYPE_PRIVATELY_OWNED_TRACK"

    /// Extensions YouTube Music accepts, lowercased
    public static let supportedExtensions: Set<String> = ["mp3", "m4a", "wma", "flac", "ogg", "opus"]
    /// Files must be smaller than this (300 MiB)
    public static let maxBytes: Int64 = 300 * 1024 * 1024

    /// Checks a file before any request, as YouTube Music would refuse it
    public static func validate(fileName: String, byteCount: Int64) throws {
        let ext = (fileName as NSString).pathExtension.lowercased()
        guard supportedExtensions.contains(ext) else { throw MusicUploadError.unsupportedFileType(ext) }
        guard byteCount > 0 else { throw MusicUploadError.emptyFile }
        guard byteCount < maxBytes else { throw MusicUploadError.fileTooLarge(byteCount) }
    }
}
