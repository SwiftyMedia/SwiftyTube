//
//  MusicUploadsTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

/// Records every request and answers from the current test's handler
private final class UploadStub: URLProtocol, @unchecked Sendable {
    struct Captured {
        var url: URL
        var headers: [String: String]
        var body: Data
    }

    struct Reply {
        var status = 200
        var headers: [String: String] = [:]
        var body = Data("{}".utf8)
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: ((URLRequest, Int) -> Reply)?
    nonisolated(unsafe) private static var captured: [Captured] = []

    static func reset(_ handler: @escaping (URLRequest, Int) -> Reply = { _, _ in Reply() }) {
        lock.withLock {
            self.handler = handler
            captured = []
        }
    }

    static var requests: [Captured] { lock.withLock { captured } }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let entry = Captured(url: url, headers: request.allHTTPHeaderFields ?? [:], body: Self.bodyData(of: request))
        let (index, handler) = Self.lock.withLock { () -> (Int, ((URLRequest, Int) -> Reply)?) in
            Self.captured.append(entry)
            return (Self.captured.count, Self.handler)
        }
        let reply = handler?(request, index) ?? Reply()
        guard let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers) else {
            return
        }
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: reply.body)
        client.urlProtocolDidFinishLoading(self)
    }

    private static func bodyData(of request: URLRequest) -> Data {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return Data() }
        var data = Data()
        stream.open()
        defer { stream.close() }
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}

private extension Data {
    var json: [String: Any]? { try? JSONSerialization.jsonObject(with: self) as? [String: Any] }
}

@Suite("Music uploads", .serialized)
struct MusicUploadsTests {
    private let signedIn = AuthState(cookies: ["SAPISID": "stub-sapisid"], sapisid: "stub-sapisid", authUserIndex: 2)
    private let sessionURL = "https://upload.youtube.com/upload/usermusic/http?authuser=2&upload_id=session-1&upload_protocol=resumable"

    private func client(_ auth: AuthState) -> InnerTubeClient {
        InnerTubeClient(config: .music, auth: auth, protocolClasses: [UploadStub.self])
    }

    private func audioFile(_ name: String, bytes: [UInt8]) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try Data(bytes).write(to: url)
        return url
    }

    // MARK: - Validation

    @Test("Only the file types YouTube Music takes, non-empty and under 300 MiB, pass validation")
    func validation() throws {
        for name in ["song.mp3", "song.m4a", "song.wma", "song.flac", "song.ogg", "song.opus", "SONG.OPUS", "mix.song.OpUs"] {
            try MusicUploads.validate(fileName: name, byteCount: 10)
        }
        for name in ["song.wav", "SONG.WAV", "song.opus.wav", "song.txt", "song"] {
            #expect(throws: MusicUploadError.self) { try MusicUploads.validate(fileName: name, byteCount: 10) }
        }
        #expect(throws: MusicUploadError.emptyFile) { try MusicUploads.validate(fileName: "song.mp3", byteCount: 0) }
        #expect(throws: MusicUploadError.fileTooLarge(MusicUploads.maxBytes)) {
            try MusicUploads.validate(fileName: "song.mp3", byteCount: MusicUploads.maxBytes)
        }
        try MusicUploads.validate(fileName: "song.mp3", byteCount: MusicUploads.maxBytes - 1)
    }

    @Test("Only an HTTPS upload.youtube.com session URL is followed")
    func uploadURLValidation() {
        #expect(MusicUploads.validatedUploadURL("https://upload.youtube.com/?upload_id=a") != nil)
        #expect(MusicUploads.validatedUploadURL(sessionURL) != nil)
        #expect(MusicUploads.validatedUploadURL("http://upload.youtube.com/upload/x") == nil)
        #expect(MusicUploads.validatedUploadURL("https://upload.youtube.com.evil.test/upload/x") == nil)
        #expect(MusicUploads.validatedUploadURL("https://user:pass@upload.youtube.com/upload/x") == nil)
        #expect(MusicUploads.validatedUploadURL("https://upload.youtube.com:8443/upload/x") == nil)
        #expect(MusicUploads.validatedUploadURL("https://upload.youtube.com/elsewhere") == nil)
    }

    // MARK: - Upload

    @Test("An upload starts a session for the signed-in account, then streams the file to the session URL")
    func uploadStreamsFileToSession() async throws {
        let bytes: [UInt8] = Array(0 ..< 200).map { UInt8($0) }
        let file = try audioFile("Demo Track & Co+1.mp3", bytes: bytes)
        let sessionURL = sessionURL
        UploadStub.reset { _, index in
            index == 1 ? .init(headers: ["X-Goog-Upload-URL": sessionURL]) : .init(headers: ["X-Goog-Upload-Status": "final"])
        }

        try await client(signedIn).uploadSong(fileURL: file)

        let requests = UploadStub.requests
        #expect(requests.count == 2)
        let start = try #require(requests.first)
        #expect(start.url.absoluteString == "https://upload.youtube.com/upload/usermusic/http?authuser=2")
        #expect(start.headers["X-Goog-Upload-Command"] == "start")
        #expect(start.headers["X-Goog-Upload-Protocol"] == "resumable")
        #expect(start.headers["X-Goog-Upload-Header-Content-Length"] == "200")
        #expect(start.headers["X-Goog-AuthUser"] == "2")
        #expect(start.headers["Origin"] == "https://music.youtube.com")
        #expect(start.headers["X-YouTube-Client-Name"] == "67")
        #expect(start.headers["Authorization"]?.hasPrefix("SAPISIDHASH ") == true)
        #expect(String(bytes: start.body, encoding: .utf8) == "filename=Demo%20Track%20%26%20Co%2B1.mp3")

        let finalize = try #require(requests.last)
        #expect(finalize.url.absoluteString == sessionURL)
        #expect(finalize.headers["X-Goog-Upload-Command"] == "upload, finalize")
        #expect(finalize.headers["X-Goog-Upload-Offset"] == "0")
        #expect(finalize.headers["Authorization"]?.hasPrefix("SAPISIDHASH ") == true)
        #expect(finalize.body == Data(bytes))
    }

    @Test("A duplicate file reports alreadyUploaded")
    func duplicateUpload() async throws {
        let file = try audioFile("song.flac", bytes: [1, 2, 3])
        let sessionURL = sessionURL
        UploadStub.reset { _, index in
            index == 1 ? .init(headers: ["X-Goog-Upload-URL": sessionURL]) : .init(status: 409)
        }
        await #expect(throws: MusicUploadError.alreadyUploaded) {
            try await client(signedIn).uploadSong(fileURL: file)
        }
        #expect(UploadStub.requests.count == 2)
    }

    @Test("A refused session start sends no file and is not retried")
    func refusedStart() async throws {
        let file = try audioFile("song.mp3", bytes: [1])
        UploadStub.reset { _, _ in .init(status: 403) }
        await #expect(throws: MusicUploadError.httpError(403)) {
            try await client(signedIn).uploadSong(fileURL: file)
        }
        #expect(UploadStub.requests.count == 1)
    }

    @Test("A refused transfer reports its HTTP status")
    func refusedTransfer() async throws {
        let file = try audioFile("song.mp3", bytes: [1])
        let sessionURL = sessionURL
        UploadStub.reset { _, index in
            index == 1 ? .init(headers: ["X-Goog-Upload-URL": sessionURL]) : .init(status: 500)
        }
        await #expect(throws: MusicUploadError.httpError(500)) {
            try await client(signedIn).uploadSong(fileURL: file)
        }
        #expect(UploadStub.requests.count == 2)
    }

    @Test("A session URL off upload.youtube.com is never followed")
    func foreignSessionURL() async throws {
        let file = try audioFile("song.mp3", bytes: [1])
        UploadStub.reset { _, _ in .init(headers: ["X-Goog-Upload-URL": "https://collector.test/upload/x"]) }
        await #expect(throws: MusicUploadError.invalidUploadURL) {
            try await client(signedIn).uploadSong(fileURL: file)
        }
        #expect(UploadStub.requests.count == 1)

        UploadStub.reset()
        await #expect(throws: MusicUploadError.missingUploadURL) {
            try await client(signedIn).uploadSong(fileURL: file)
        }
    }

    @Test("Invalid files and signed-out sessions never touch the network")
    func refusedBeforeSending() async throws {
        UploadStub.reset()
        let wav = try audioFile("song.wav", bytes: [1])
        await #expect(throws: MusicUploadError.unsupportedFileType("wav")) {
            try await client(signedIn).uploadSong(fileURL: wav)
        }
        let empty = try audioFile("song.mp3", bytes: [])
        await #expect(throws: MusicUploadError.emptyFile) {
            try await client(signedIn).uploadSong(fileURL: empty)
        }
        let song = try audioFile("song.mp3", bytes: [1])
        await #expect(throws: MusicUploadError.signInRequired) {
            try await client(.guest).uploadSong(fileURL: song)
        }
        await #expect(throws: MusicUploadError.signInRequired) {
            _ = try await client(.guest).uploadedSongs()
        }
        await #expect(throws: MusicUploadError.signInRequired) {
            try await client(.guest).deleteUpload(entityId: "t_po_x")
        }
        #expect(UploadStub.requests.isEmpty)
    }

    // MARK: - Browse and delete

    @Test("Uploaded songs follow continuations with the web client and drop repeats")
    func uploadedSongsPaginate() async throws {
        let first = UploadFixtures.songsPage([
            UploadFixtures.shuffleRow,
            UploadFixtures.songRow(videoId: "vid1", entityId: "t_po_1", title: "One", artist: "Me", album: "A", duration: "1:00")
        ], continuation: "page-2")
        let second = UploadFixtures.songsContinuation([
            UploadFixtures.songRow(videoId: "vid1", entityId: "t_po_1", title: "One", artist: "Me", album: "A", duration: "1:00"),
            UploadFixtures.songRow(videoId: "vid2", entityId: "t_po_2", title: "Two", artist: "Me", album: "A", duration: "2:00")
        ], continuation: nil)
        let pages = [first, second].compactMap { try? JSONSerialization.data(withJSONObject: $0) }
        UploadStub.reset { _, index in .init(body: pages[min(index, pages.count) - 1]) }

        let songs = try await client(signedIn).uploadedSongs()

        #expect(songs.map(\.videoId) == ["vid1", "vid2"])
        let bodies = UploadStub.requests.compactMap(\.body.json)
        #expect(bodies.count == 2)
        #expect(bodies.first?["browseId"] as? String == MusicUploads.songsBrowseId)
        #expect(bodies.last?["continuation"] as? String == "page-2")
        for body in bodies {
            let context = body["context"] as? [String: Any]
            #expect((context?["client"] as? [String: Any])?["clientName"] as? String == "WEB_REMIX")
        }
    }

    @Test("Deleting sends the entity id")
    func deleteUpload() async throws {
        UploadStub.reset()

        try await client(signedIn).deleteUpload(entityId: "t_po_song")

        let requests = UploadStub.requests
        #expect(requests.map(\.url.path) == ["/youtubei/v1/music/delete_privately_owned_entity"])
        #expect(requests.compactMap { $0.body.json?["entityId"] as? String } == ["t_po_song"])
    }

    @Test("Uploaded tracks resolve through the signed-in web client only")
    func uploadedTrackChain() {
        #expect(ClientFallbackChain.uploads.map(\.client.clientName) == ["WEB_REMIX"])
    }

    // MARK: - Playlist covers

    private static let succeeded = Data(#"{"status":"STATUS_SUCCEEDED"}"#.utf8)
    private static let thumbnailKey = ["type": "PLAYLIST_IMAGE_TYPE_CUSTOM_THUMBNAIL", "name": "studio_square_thumbnail"]

    @Test("A playlist cover uploads the image, then sets its blob id on the bare playlist id")
    func setPlaylistCover() async throws {
        let image = Data([0xFF, 0xD8, 0xFF, 0x01])
        UploadStub.reset { _, index in
            switch index {
            case 1: .init(headers: ["X-Goog-Upload-Id": "up+1"])
            case 2: .init(body: Data(#"{"encryptedBlobId":"blob-1"}"#.utf8))
            default: .init(body: Self.succeeded)
            }
        }

        try await client(signedIn).setPlaylistCover(playlistId: "VLPL123", imageData: image)

        let requests = UploadStub.requests
        #expect(requests.count == 3)
        let start = try #require(requests.first)
        #expect(start.url == RequestBuilder.playlistCoverUploadURL)
        #expect(start.headers["X-Goog-Upload-Command"] == "start")
        #expect(start.headers["X-Goog-Upload-Protocol"] == "resumable")
        #expect(start.headers["X-Goog-Upload-Header-Content-Length"] == "4")
        #expect(start.headers["X-Goog-AuthUser"] == "2")
        #expect(start.headers["Authorization"]?.hasPrefix("SAPISIDHASH ") == true)

        let upload = requests[1]
        #expect(upload.url.query == "upload_id=up%2B1&upload_protocol=resumable")
        #expect(upload.headers["X-Goog-Upload-Command"] == "upload, finalize")
        #expect(upload.headers["X-Goog-Upload-Offset"] == "0")
        #expect(upload.body == image)

        let apply = try #require(requests.last)
        #expect(apply.url.path == "/youtubei/v1/browse/edit_playlist")
        let body = try #require(apply.body.json)
        #expect(body["playlistId"] as? String == "PL123")
        let action = try #require((body["actions"] as? [[String: Any]])?.first)
        #expect(action["action"] as? String == "ACTION_SET_CUSTOM_THUMBNAIL")
        let added = try #require(action["addedCustomThumbnail"] as? [String: Any])
        #expect(added["playlistScottyEncryptedBlobId"] as? String == "blob-1")
        #expect(added["imageKey"] as? [String: String] == Self.thumbnailKey)
        let context = body["context"] as? [String: Any]
        #expect((context?["client"] as? [String: Any])?["clientName"] as? String == "WEB_REMIX")
    }

    @Test("Removing a playlist cover sends the remove action only")
    func removePlaylistCover() async throws {
        UploadStub.reset { _, _ in .init(body: Self.succeeded) }

        try await client(signedIn).removePlaylistCover(playlistId: "PL123")

        let requests = UploadStub.requests
        #expect(requests.map(\.url.path) == ["/youtubei/v1/browse/edit_playlist"])
        let action = (requests.first?.body.json?["actions"] as? [[String: Any]])?.first
        #expect(action?["action"] as? String == "ACTION_REMOVE_CUSTOM_THUMBNAIL")
        #expect(action?["deletedCustomThumbnail"] as? [String: String] == Self.thumbnailKey)
    }

    @Test("A cover the server refuses or never returns a blob id for leaves the playlist alone")
    func refusedPlaylistCover() async throws {
        let image = Data([1, 2, 3])
        UploadStub.reset { _, _ in .init(status: 403) }
        await #expect(throws: PlaylistCoverError.httpError(403)) {
            try await client(signedIn).setPlaylistCover(playlistId: "PL123", imageData: image)
        }
        #expect(UploadStub.requests.count == 1)

        UploadStub.reset { _, index in index == 1 ? .init(headers: ["X-Goog-Upload-Id": "up-1"]) : .init() }
        await #expect(throws: PlaylistCoverError.missingBlobId) {
            try await client(signedIn).setPlaylistCover(playlistId: "PL123", imageData: image)
        }
        #expect(UploadStub.requests.count == 2)

        // The edit itself refused, with and without an error body
        let refusal = Data(#"{"error":{"code":400,"message":"Request contains an invalid argument.","status":"INVALID_ARGUMENT"}}"#.utf8)
        UploadStub.reset { _, _ in .init(status: 400, body: refusal) }
        await #expect(throws: PlaylistCoverError.refused("Request contains an invalid argument.")) {
            try await client(signedIn).removePlaylistCover(playlistId: "PL123")
        }
        UploadStub.reset { _, _ in .init(body: Data(#"{"status":"STATUS_FAILED"}"#.utf8)) }
        await #expect(throws: PlaylistCoverError.refused(nil)) {
            try await client(signedIn).removePlaylistCover(playlistId: "PL123")
        }

        UploadStub.reset()
        await #expect(throws: PlaylistCoverError.signInRequired) {
            try await client(.guest).setPlaylistCover(playlistId: "PL123", imageData: image)
        }
        await #expect(throws: PlaylistCoverError.emptyImage) {
            try await client(signedIn).setPlaylistCover(playlistId: "PL123", imageData: Data())
        }
        #expect(UploadStub.requests.isEmpty)
    }
}
