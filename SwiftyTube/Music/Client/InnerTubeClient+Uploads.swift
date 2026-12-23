//
//  InnerTubeClient+Uploads.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation

// Uploaded music: list, upload and delete
public extension InnerTubeClient {
    /// True when the session can browse and change uploads
    var canManageUploads: Bool {
        auth.sapisid != nil && !auth.cookies.isEmpty
    }

    /// Every uploaded song as YouTube Music lists them, all pages
    func uploadedSongs(maxPages: Int = 50) async throws -> [UploadedSong] {
        guard canManageUploads else { throw MusicUploadError.signInRequired }
        var songs: [UploadedSong] = []
        var token: String?
        var seenTokens = Set<String>()
        repeat {
            let page = if let token {
                try await browseNode(continuation: token, client: .webRemix)
            } else {
                try await browseNode(browseId: MusicUploads.songsBrowseId, client: .webRemix)
            }
            songs += UploadedLibraryParser.songs(in: page)
            token = UploadedLibraryParser.continuationToken(in: page)
            if let token, !seenTokens.insert(token).inserted {
                throw InnerTubeError.truncatedResponse("uploads: repeated continuation token")
            }
            if token != nil, seenTokens.count >= maxPages {
                throw InnerTubeError.truncatedResponse("uploads: hit \(maxPages)-page cap")
            }
        } while token != nil
        var seen = Set<String>()
        return songs.filter { seen.insert($0.videoId).inserted }
    }

    /// Uploads an audio file to the account's YouTube Music uploads, streamed from disk. Throws `MusicUploadError`
    func uploadSong(fileURL: URL) async throws {
        let name = fileURL.lastPathComponent
        guard canManageUploads else { throw MusicUploadError.signInRequired }
        let byteCount: Int64
        do {
            let values = try fileURL.resourceValues(forKeys: [.fileSizeKey])
            byteCount = Int64(values.fileSize ?? 0)
        } catch {
            throw MusicUploadError.fileUnreadable
        }
        try MusicUploads.validate(fileName: name, byteCount: byteCount)

        let start = RequestBuilder.buildUploadStartRequest(config: config, auth: auth, fileName: name, byteCount: byteCount)
        let (_, startResponse) = try await session.data(for: start)
        absorbRotatedCookies(for: start)
        let startStatus = (startResponse as? HTTPURLResponse)?.statusCode ?? 0
        guard (200 ... 299).contains(startStatus) else {
            SwiftyTubeLog.error("[Uploads] start failed status=\(startStatus)")
            throw MusicUploadError.httpError(startStatus)
        }
        guard let location = (startResponse as? HTTPURLResponse)?.value(forHTTPHeaderField: "X-Goog-Upload-URL") else {
            throw MusicUploadError.missingUploadURL
        }
        guard let uploadURL = MusicUploads.validatedUploadURL(location) else { throw MusicUploadError.invalidUploadURL }

        let finalize = RequestBuilder.buildUploadFinalizeRequest(uploadURL: uploadURL, config: config, auth: auth)
        // The song lands in the uploads
        forgetRunningReads()
        defer { forgetRunningReads() }
        let (_, response) = try await session.upload(for: finalize, fromFile: fileURL)
        absorbRotatedCookies(for: finalize)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200 ... 299:
            SwiftyTubeLog.debug("[Uploads] uploaded bytes=\(byteCount)")
        case 409:
            // YouTube Music refuses a file the account already uploaded
            throw MusicUploadError.alreadyUploaded
        default:
            SwiftyTubeLog.error("[Uploads] finalize failed status=\(status)")
            throw MusicUploadError.httpError(status)
        }
    }

    /// Deletes an uploaded song by its `UploadedSong.entityId`. Can't be undone
    func deleteUpload(entityId: String) async throws {
        guard canManageUploads else { throw MusicUploadError.signInRequired }
        let body: [String: Any] = [
            "context": contextDict(client: .webRemix, locale: nil),
            "entityId": entityId
        ]
        _ = try await post(endpoint: "music/delete_privately_owned_entity", body: body, client: .webRemix, retryPolicy: .singleAttempt)
    }
}

extension MusicUploads {
    /// The upload session URL, if it is an HTTPS upload.youtube.com URL without credentials
    static func validatedUploadURL(_ value: String) -> URL? {
        guard let components = URLComponents(string: value),
              components.scheme == "https",
              components.host == "upload.youtube.com",
              components.port == nil || components.port == 443,
              components.user == nil, components.password == nil,
              components.path.isEmpty || components.path == "/" || components.path.hasPrefix("/upload/") else { return nil }
        return components.url
    }
}

// MARK: - Requests

extension RequestBuilder {
    static let uploadOrigin = YouTubeService.music.origin

    /// Starts a resumable upload session for one file
    static func buildUploadStartRequest(config: SwiftyTubeConfig, auth: AuthState, fileName: String, byteCount: Int64) -> URLRequest {
        let authUser = auth.authUserIndex ?? 0
        var request = URLRequest(url: URL(string: "https://upload.youtube.com/upload/usermusic/http?authuser=\(authUser)")!)
        request.httpMethod = "POST"
        applyUploadHeaders(to: &request, config: config, auth: auth)
        request.setValue("start", forHTTPHeaderField: "X-Goog-Upload-Command")
        request.setValue("\(byteCount)", forHTTPHeaderField: "X-Goog-Upload-Header-Content-Length")
        request.setValue("resumable", forHTTPHeaderField: "X-Goog-Upload-Protocol")
        request.httpBody = Data("filename=\(formEncoded(fileName))".utf8)
        return request
    }

    /// Sends the file's bytes and closes the session
    static func buildUploadFinalizeRequest(uploadURL: URL, config: SwiftyTubeConfig, auth: AuthState) -> URLRequest {
        var request = URLRequest(url: uploadURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 600
        applyUploadHeaders(to: &request, config: config, auth: auth)
        request.setValue("upload, finalize", forHTTPHeaderField: "X-Goog-Upload-Command")
        request.setValue("0", forHTTPHeaderField: "X-Goog-Upload-Offset")
        return request
    }

    /// The WEB_REMIX headers music.youtube.com sends to upload.youtube.com
    static func applyUploadHeaders(to request: inout URLRequest, config: SwiftyTubeConfig, auth: AuthState) {
        let client = YouTubeClient.webRemix
        request.setValue("application/x-www-form-urlencoded;charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "X-Goog-Api-Format-Version")
        request.setValue("\(client.clientId)", forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(client.clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        request.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(uploadOrigin, forHTTPHeaderField: "Origin")
        request.setValue(uploadOrigin, forHTTPHeaderField: "X-Origin")
        request.setValue(uploadOrigin + "/", forHTTPHeaderField: "Referer")
        request.setValue(config.acceptLanguage, forHTTPHeaderField: "Accept-Language")
        request.setValue("\(auth.authUserIndex ?? 0)", forHTTPHeaderField: "X-Goog-AuthUser")
        if let pageId = auth.pageId { request.setValue(pageId, forHTTPHeaderField: "X-Goog-PageId") }
        if let visitorData = auth.visitorData { request.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id") }
        if !auth.cookies.isEmpty {
            request.setValue(auth.cookies.map { "\($0.key)=\($0.value)" }.joined(separator: "; "), forHTTPHeaderField: "Cookie")
        }
        if let authorization = authorizationHeader(auth: auth, origin: uploadOrigin) {
            request.setValue(authorization, forHTTPHeaderField: "Authorization")
        }
    }

    /// `application/x-www-form-urlencoded` value: only unreserved characters stay as they are
    static func formEncoded(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
