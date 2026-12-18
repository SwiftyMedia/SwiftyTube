//
//  SabrTestSupport.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation

@testable import SwiftyTube

// MARK: - UMP writing

enum UmpWriter {
    static func varint(_ value: Int) -> [UInt8] {
        switch value {
        case ..<0x80:
            return [UInt8(value)]
        case ..<0x4000:
            return [UInt8(0x80 | (value & 0x3F)), UInt8(value >> 6)]
        case ..<0x20_0000:
            return [UInt8(0xC0 | (value & 0x1F)), UInt8((value >> 5) & 0xFF), UInt8(value >> 13)]
        case ..<0x1000_0000:
            return [UInt8(0xE0 | (value & 0x0F)), UInt8((value >> 4) & 0xFF), UInt8((value >> 12) & 0xFF), UInt8(value >> 20)]
        default:
            return [0xF0, UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 24) & 0xFF)]
        }
    }

    static func part(_ type: Int, _ payload: [UInt8]) -> [UInt8] {
        varint(type) + varint(payload.count) + payload
    }

    /// Splits `bytes` into pieces of the given sizes, cycling, so varints and parts straddle pieces
    static func split(_ bytes: [UInt8], sizes: [Int] = [1, 7, 3, 64, 2, 13, 512, 5]) -> [[UInt8]] {
        var pieces: [[UInt8]] = []
        var position = 0
        var index = 0
        while position < bytes.count {
            let size = min(sizes[index % sizes.count], bytes.count - position)
            pieces.append(Array(bytes[position ..< position + size]))
            position += size
            index += 1
        }
        return pieces
    }
}

extension ProtoWriter {
    static func build(_ body: (inout ProtoWriter) -> Void) -> [UInt8] {
        var writer = ProtoWriter()
        body(&writer)
        return writer.output
    }
}

// MARK: - A synthetic audio file

/// An init segment with a real index (MP4 `sidx` or WebM `Cues`) followed by media segments of known bytes
struct SabrTestFile {
    struct Segment {
        let sequence: Int
        let start: Int64
        let data: [UInt8]
        let startMs: Int64
        let durationMs: Int64
    }

    let container: String
    let initData: [UInt8]
    let segments: [Segment]

    var bytes: [UInt8] { initData + segments.flatMap(\.data) }
    var totalLength: Int64 { Int64(initData.count + segments.reduce(0) { $0 + $1.data.count }) }
    var durationMs: Int64 { segments.reduce(0) { $0 + $1.durationMs } }
    var mimeType: String { container == "mp4" ? "audio/mp4; codecs=\"mp4a.40.2\"" : "audio/webm; codecs=\"opus\"" }

    init(container: String, sizes: [Int] = [3000, 4100, 2500, 5200, 3300, 4700, 2900, 3800], durationMs: Int64 = 5000) {
        self.container = container
        let header: [UInt8]
        if container == "mp4" {
            header = Self.mp4Header(sizes: sizes, durationMs: durationMs)
        } else {
            header = Self.webmHeader(sizes: sizes, durationMs: durationMs)
        }
        initData = header
        var start = Int64(header.count)
        var segments: [Segment] = []
        for (index, size) in sizes.enumerated() {
            let data = (0 ..< size).map { UInt8(truncatingIfNeeded: ($0 * 31 + index * 97 + 11) ^ ($0 >> 8)) }
            segments.append(Segment(sequence: index + 1, start: start, data: data, startMs: Int64(index) * durationMs, durationMs: durationMs))
            start += Int64(size)
        }
        self.segments = segments
    }

    private static func box(_ type: String, _ payload: [UInt8]) -> [UInt8] {
        be32(8 + payload.count) + Array(type.utf8) + payload
    }

    private static func be32(_ value: Int) -> [UInt8] {
        [UInt8((value >> 24) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
    }

    private static func mp4Header(sizes: [Int], durationMs: Int64) -> [UInt8] {
        let ftyp = box("ftyp", Array("dash".utf8) + be32(0) + Array("iso6mp41".utf8))
        let moov = box("moov", [UInt8](repeating: 0x2A, count: 600))
        var sidx: [UInt8] = [0, 0, 0, 0] + be32(1) + be32(1000) + be32(0) + be32(0) + [0, 0]
        sidx += [UInt8(sizes.count >> 8), UInt8(sizes.count & 0xFF)]
        for size in sizes {
            sidx += be32(size) + be32(Int(durationMs)) + be32(0x9000_0000)
        }
        return ftyp + moov + box("sidx", sidx)
    }

    /// EBML element with an 8-byte size
    private static func element(_ id: [UInt8], _ payload: [UInt8]) -> [UInt8] {
        var size: [UInt8] = [0x01]
        for shift in stride(from: 48, through: 0, by: -8) {
            size.append(UInt8((payload.count >> shift) & 0xFF))
        }
        return id + size + payload
    }

    private static func webmHeader(sizes: [Int], durationMs: Int64) -> [UInt8] {
        let ebml = element([0x1A, 0x45, 0xDF, 0xA3], element([0x42, 0x82], Array("webm".utf8)))
        let info = element([0x15, 0x49, 0xA9, 0x66], element([0x2A, 0xD7, 0xB1], be32(1_000_000)))
        let tracks = element([0x16, 0x54, 0xAE, 0x6B], [UInt8](repeating: 0x11, count: 300))
        // Cue sizes do not depend on the values, so build once to measure, then for real
        func cues(_ offset: Int) -> [UInt8] {
            var points: [UInt8] = []
            var position = offset
            for (index, size) in sizes.enumerated() {
                let positions = element([0xF7], [1]) + element([0xF1], be32(position))
                points += element([0xBB], element([0xB3], be32(index * Int(durationMs))) + element([0xB7], positions))
                position += size
            }
            return element([0x1C, 0x53, 0xBB, 0x6B], points)
        }
        let segmentHead: [UInt8] = [0x18, 0x53, 0x80, 0x67, 0x01, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]
        let firstCluster = info.count + tracks.count + cues(0).count
        return ebml + segmentHead + info + tracks + cues(firstCluster)
    }
}

// MARK: - A /player response

enum SabrFixture {
    static let audioItag = 251
    static let lastModified: Int64 = 1_714_000_000_000_001
    static let audioXtags = "CggKA2xhbmcSAWVu"
    static let videoItag = 160

    /// A WEB_REMIX `/player` answer with only a SABR URL: no format has a URL or cipher
    static func playerResponse(
        host: String = "rr1---sn-test.googlevideo.com",
        file: SabrTestFile? = nil,
        contentLength: String? = nil,
        includeSabrURL: Bool = true,
        includeConfig: Bool = true
    ) -> [String: Any] {
        let mime = file?.mimeType ?? "audio/webm; codecs=\"opus\""
        let itag = file?.container == "mp4" ? 140 : audioItag
        var streaming: [String: Any] = [
            "expiresInSeconds": "21540",
            "adaptiveFormats": [
                [
                    "itag": 248, "mimeType": "video/webm; codecs=\"vp9\"", "bitrate": 2_000_000, "width": 1920, "height": 1080,
                    "lastModified": "1714000000000003", "contentLength": "90000000", "approxDurationMs": "40000"
                ],
                [
                    "itag": videoItag, "mimeType": "video/mp4; codecs=\"avc1.4d400c\"", "bitrate": 80000, "width": 256, "height": 144,
                    "lastModified": "1714000000000002", "contentLength": "900000", "approxDurationMs": "40000", "xtags": "CgcKAnZpEgEx"
                ],
                [
                    "itag": 249, "mimeType": "audio/webm; codecs=\"opus\"", "bitrate": 60000, "audioQuality": "AUDIO_QUALITY_LOW",
                    "audioChannels": 2, "lastModified": "1714000000000004", "contentLength": "300000", "approxDurationMs": "40000"
                ],
                [
                    "itag": itag, "mimeType": mime, "bitrate": 140_000, "audioQuality": "AUDIO_QUALITY_MEDIUM",
                    "audioChannels": 2, "lastModified": String(lastModified), "xtags": audioXtags,
                    "contentLength": contentLength ?? String(file?.totalLength ?? 640_000),
                    "approxDurationMs": String(file?.durationMs ?? 40000),
                    "loudnessDb": -3.5
                ]
            ] as [[String: Any]]
        ]
        if includeSabrURL {
            streaming["serverAbrStreamingUrl"] = "https://\(host)/videoplayback?expire=1&ei=abc&n=Zx9yQ&sabr=1"
        }
        var response: [String: Any] = [
            "responseContext": ["visitorData": "CgtWaXNpdG9yRGF0YQ%3D%3D"],
            "playabilityStatus": ["status": "OK"],
            "streamingData": streaming,
            "videoDetails": ["videoId": "dQw4w9WgXcQ", "title": "Song", "author": "Artist", "lengthSeconds": "40"]
        ]
        if includeConfig {
            response["playerConfig"] = [
                "audioConfig": ["loudnessDb": -2.5],
                "mediaCommonConfig": ["mediaUstreamerRequestConfig": ["videoPlaybackUstreamerConfig": "CAESBHRlc3QaAggB"]]
            ]
        }
        return response
    }

    static func bootstrap(file: SabrTestFile, host: String, poToken: String? = nil, contentLength: String? = nil) throws -> SabrBootstrap {
        let response = playerResponse(host: host, file: file, contentLength: contentLength)
        guard let bootstrap = SabrBootstrap.from(playerResponse: response, client: .webRemix, poToken: poToken) else {
            throw SabrError("Fixture did not bootstrap")
        }
        return bootstrap
    }
}

// MARK: - URLProtocol stub routing by host

/// Answers each request from the handler registered for its host, delivering the body in pieces
final class SabrStub: URLProtocol, @unchecked Sendable {
    struct Reply {
        var status = 200
        var headers = ["Content-Type": "application/vnd.yt-ump"]
        var pieces: [[UInt8]] = []
    }

    typealias Handler = @Sendable (URLRequest, Data) -> Reply

    private static let lock = NSLock()
    nonisolated(unsafe) private static var handlers: [String: Handler] = [:]

    static func register(host: String, _ handler: @escaping Handler) {
        lock.withLock { handlers[host] = handler }
    }

    static func unregister(host: String) {
        lock.withLock { _ = handlers.removeValue(forKey: host) }
    }

    static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SabrStub.self]
        return URLSession(configuration: config)
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let handler = Self.lock.withLock { Self.handlers[url.host ?? ""] }
        let reply = handler?(request, Self.bodyData(of: request)) ?? Reply(status: 404, headers: [:])
        guard let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers) else {
            return
        }
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        for piece in reply.pieces {
            client.urlProtocol(self, didLoad: Data(piece))
        }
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

// MARK: - A fake googlevideo SABR endpoint

/// What the stream sent in one SABR request
struct SabrSeenRequest {
    let url: URL
    let headers: [String: String]
    let playerTimeMs: Int64
    let initializedItags: [Int]
    let bufferedEnd: Int?
    let poToken: [UInt8]?
    let playbackCookie: [UInt8]?
}

/// Serves `file` the way googlevideo does: the init segment until the format is initialized, then
/// a few segments from the buffered end (or the segment covering the player time)
final class FakeSabrServer: @unchecked Sendable {
    enum Script {
        case normal
        case redirect(host: String)
        case status(Int)
        case empty
        case protection(status: Int)
        case error
        case backoff(Int64)
        /// The format's metadata without its init segment or any media
        case metadataOnly
    }

    let file: SabrTestFile
    let host: String
    let itag: Int
    var segmentsPerResponse = 3
    /// Byte offset every media segment claims, in place of its real one
    var mediaStartOverride: Int64?
    private let lock = NSLock()
    private var scripts: [Script]
    private var seen: [SabrSeenRequest] = []
    private var requestWaiters: [Int: (count: Int, continuation: CheckedContinuation<Void, Error>)] = [:]
    private var nextWaiterId = 0
    private var cookieCounter = 0

    init(file: SabrTestFile, host: String = "rr\(UInt32.random(in: 1 ... 999_999))---sn-test.googlevideo.com", scripts: [Script] = []) {
        self.file = file
        self.host = host
        self.itag = file.container == "mp4" ? 140 : SabrFixture.audioItag
        self.scripts = scripts
        SabrStub.register(host: host) { [weak self] request, body in
            self?.reply(request, body) ?? SabrStub.Reply(status: 500)
        }
    }

    deinit {
        SabrStub.unregister(host: host)
    }

    /// Also answer at `other`, as after a redirect
    func alsoServe(_ other: String) {
        SabrStub.register(host: other) { [weak self] request, body in
            self?.reply(request, body) ?? SabrStub.Reply(status: 500)
        }
    }

    var requests: [SabrSeenRequest] { lock.withLock { seen } }

    /// Scripts for the requests still to come
    func enqueue(_ more: Script...) {
        lock.withLock { scripts += more }
    }

    struct WaitTimedOut: Error {}

    /// Returns once `count` requests have arrived; throws `WaitTimedOut` after `timeout`, or `CancellationError`
    func waitForRequests(_ count: Int, timeout: Duration = .seconds(10)) async throws {
        let id = lock.withLock {
            nextWaiterId += 1
            return nextWaiterId
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let ready: Result<Void, Error>? = lock.withLock {
                    if seen.count >= count { return .success(()) }
                    if Task.isCancelled { return .failure(CancellationError()) }
                    requestWaiters[id] = (count, continuation)
                    return nil
                }
                if let ready {
                    continuation.resume(with: ready)
                    return
                }
                Task { [weak self] in
                    try? await Task.sleep(for: timeout)
                    self?.failWaiter(id, WaitTimedOut())
                }
            }
        } onCancel: {
            failWaiter(id, CancellationError())
        }
    }

    /// Removed under the lock that signals arrivals, so a waiter is resumed exactly once
    private func failWaiter(_ id: Int, _ error: Error) {
        lock.withLock { requestWaiters.removeValue(forKey: id) }?.continuation.resume(throwing: error)
    }

    private func reply(_ request: URLRequest, _ body: Data) -> SabrStub.Reply {
        guard let url = request.url, let seenRequest = try? Self.parse(body, url: url, headers: request.allHTTPHeaderFields ?? [:], itag: itag) else {
            return SabrStub.Reply(status: 400)
        }
        let (script, arrived) = lock.withLock { () -> (Script, [CheckedContinuation<Void, Error>]) in
            seen.append(seenRequest)
            let count = seen.count
            let ids = requestWaiters.filter { $0.value.count <= count }.map(\.key)
            let arrived = ids.compactMap { requestWaiters.removeValue(forKey: $0)?.continuation }
            return (scripts.isEmpty ? .normal : scripts.removeFirst(), arrived)
        }
        for waiter in arrived { waiter.resume() }
        var parts: [UInt8] = []
        switch script {
        case .redirect(let target):
            parts += UmpWriter.part(UmpPartType.sabrRedirect, ProtoWriter.build {
                $0.string(1, "https://\(target)/videoplayback?expire=1&sabr=1")
            })
            return SabrStub.Reply(pieces: UmpWriter.split(parts))
        case .status(let code):
            return SabrStub.Reply(status: code, headers: ["Retry-After": "1"])
        case .empty:
            parts += policy(backoff: 0)
            return SabrStub.Reply(pieces: UmpWriter.split(parts))
        case .protection(let status):
            parts += UmpWriter.part(UmpPartType.streamProtectionStatus, ProtoWriter.build { $0.int32(1, status) })
            return SabrStub.Reply(pieces: UmpWriter.split(parts))
        case .error:
            parts += UmpWriter.part(UmpPartType.sabrError, ProtoWriter.build {
                $0.string(1, "sabr.malformed_config")
                $0.int32(2, 3)
            })
            return SabrStub.Reply(pieces: UmpWriter.split(parts))
        case .metadataOnly:
            parts += formatMetadata() + policy(backoff: 0)
            return SabrStub.Reply(pieces: UmpWriter.split(parts))
        case .backoff(let ms):
            parts += media(for: seenRequest) + policy(backoff: ms)
        case .normal:
            parts += media(for: seenRequest) + policy(backoff: 0)
        }
        return SabrStub.Reply(pieces: UmpWriter.split(parts))
    }

    private func media(for request: SabrSeenRequest) -> [UInt8] {
        var parts: [UInt8] = []
        var headerId = 0
        if request.poToken != nil {
            // Attestation accepted
            parts += UmpWriter.part(UmpPartType.streamProtectionStatus, ProtoWriter.build { $0.int32(1, 1) })
        }
        if !request.initializedItags.contains(itag) {
            parts += formatMetadata()
            parts += segmentParts(headerId: headerId, initPiece)
            headerId += 1
            // A video segment for the discard format, which must be ignored
            let video = Piece(sequence: 1, start: 0, data: [9, 9, 9], startMs: 0, durationMs: 5000, itag: SabrFixture.videoItag)
            parts += segmentParts(headerId: headerId, video)
            headerId += 1
        }
        let first: Int
        if let end = request.bufferedEnd {
            first = end + 1
        } else {
            first = file.segments.first { request.playerTimeMs >= $0.startMs && request.playerTimeMs < $0.startMs + $0.durationMs }?.sequence
                ?? file.segments.count + 1
        }
        let last = min(file.segments.count, first + segmentsPerResponse - 1)
        if first <= last {
            for segment in file.segments[(first - 1) ... (last - 1)] {
                let piece = Piece(
                    sequence: segment.sequence, start: mediaStartOverride ?? segment.start, data: segment.data,
                    startMs: segment.startMs, durationMs: segment.durationMs
                )
                parts += segmentParts(headerId: headerId, piece)
                headerId += 1
            }
        }
        if last >= file.segments.count {
            parts += UmpWriter.part(UmpPartType.endOfTrack, [])
        }
        return parts
    }

    private func formatMetadata() -> [UInt8] {
        UmpWriter.part(UmpPartType.formatInitializationMetadata, ProtoWriter.build { meta in
            meta.message(2) { format in
                format.int32(1, itag)
                format.int64(2, SabrFixture.lastModified)
                format.string(3, SabrFixture.audioXtags)
            }
            meta.int64(3, file.durationMs)
            meta.int32(4, file.segments.count)
        })
    }

    private var initPiece: Piece {
        Piece(sequence: nil, start: 0, data: file.initData, startMs: 0, durationMs: 0)
    }

    private func policy(backoff: Int64) -> [UInt8] {
        let cookie = lock.withLock { () -> Int in
            cookieCounter += 1
            return cookieCounter
        }
        return UmpWriter.part(UmpPartType.nextRequestPolicy, ProtoWriter.build { policy in
            policy.int64(1, 15000)
            policy.int64(4, backoff)
            policy.bytes(7, Array("cookie-\(cookie)".utf8))
        })
    }

    /// One segment to send; no sequence number marks the init segment, an itag a video segment
    private struct Piece {
        var sequence: Int?
        var start: Int64
        var data: [UInt8]
        var startMs: Int64
        var durationMs: Int64
        var itag: Int?
    }

    /// Header, the payload in two MEDIA parts, and MEDIA_END
    private func segmentParts(headerId: Int, _ piece: Piece) -> [UInt8] {
        let data = piece.data
        let header = ProtoWriter.build { header in
            header.int32(1, headerId)
            header.string(2, "dQw4w9WgXcQ")
            if let itag = piece.itag {
                header.int32(3, itag)
                header.int64(4, 1_714_000_000_000_002)
            } else {
                // The audio format as a FormatId message, xtags included
                header.message(13) { format in
                    format.int32(1, self.itag)
                    format.int64(2, SabrFixture.lastModified)
                    format.string(3, SabrFixture.audioXtags)
                }
            }
            header.int64(6, piece.start)
            if let sequence = piece.sequence { header.int32(9, sequence) } else { header.bool(8, true) }
            header.int64(11, piece.startMs)
            header.int64(12, piece.durationMs)
            header.int64(14, Int64(data.count))
        }
        let half = data.count / 2
        return UmpWriter.part(UmpPartType.mediaHeader, header)
            + UmpWriter.part(UmpPartType.media, [UInt8(headerId)] + data[..<half])
            + UmpWriter.part(UmpPartType.media, [UInt8(headerId)] + data[half...])
            + UmpWriter.part(UmpPartType.mediaEnd, [UInt8(headerId)])
    }

    static func parse(_ body: Data, url: URL, headers: [String: String], itag: Int) throws -> SabrSeenRequest {
        var reader = try ProtoReader([UInt8](body))
        var playerTimeMs: Int64 = 0
        var initialized: [Int] = []
        var bufferedEnd: Int?
        var poToken: [UInt8]?
        var cookie: [UInt8]?
        while reader.hasRemaining {
            let tag = try reader.tag()
            switch tag.field {
            case 1:
                var abr = try reader.slice()
                while abr.hasRemaining {
                    let inner = try abr.tag()
                    if inner.field == 28 { playerTimeMs = try abr.unsigned() } else { try abr.skip(inner) }
                }
            case 2:
                var format = try reader.slice()
                while format.hasRemaining {
                    let inner = try format.tag()
                    if inner.field == 1 { initialized.append(try format.int()) } else { try format.skip(inner) }
                }
            case 3:
                var range = try reader.slice()
                var rangeItag = 0
                var end = 0
                while range.hasRemaining {
                    let inner = try range.tag()
                    switch inner.field {
                    case 1:
                        var format = try range.slice()
                        while format.hasRemaining {
                            let field = try format.tag()
                            if field.field == 1 { rangeItag = try format.int() } else { try format.skip(field) }
                        }
                    case 5:
                        end = try range.int()
                    default:
                        try range.skip(inner)
                    }
                }
                if rangeItag == itag { bufferedEnd = end }
            case 19:
                var context = try reader.slice()
                while context.hasRemaining {
                    let inner = try context.tag()
                    switch inner.field {
                    case 2: poToken = try context.bytes()
                    case 3: cookie = try context.bytes()
                    default: try context.skip(inner)
                    }
                }
            default:
                try reader.skip(tag)
            }
        }
        return SabrSeenRequest(
            url: url, headers: headers, playerTimeMs: playerTimeMs, initializedItags: initialized,
            bufferedEnd: bufferedEnd, poToken: poToken, playbackCookie: cookie
        )
    }
}

/// Records the delays a stream asks for instead of sleeping
final class SleepRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Int64] = []

    var delays: [Int64] { lock.withLock { values } }

    var sleep: @Sendable (Int64) async throws -> Void {
        { [self] ms in lock.withLock { values.append(ms) } }
    }
}

/// Opens once; waiters before and after get through
final class TestGate: @unchecked Sendable {
    private let lock = NSLock()
    private var isOpen = false
    private var waiters: [Int: CheckedContinuation<Bool, Never>] = [:]
    private var nextId = 0

    func open() {
        let waiting = lock.withLock {
            isOpen = true
            defer { waiters = [:] }
            return Array(waiters.values)
        }
        for waiter in waiting { waiter.resume(returning: true) }
    }

    /// True once open; false if it stayed shut for `timeout`
    func wait(timeout: Duration = .seconds(10)) async -> Bool {
        let id = lock.withLock {
            nextId += 1
            return nextId
        }
        return await withCheckedContinuation { continuation in
            let opened = lock.withLock {
                if !isOpen { waiters[id] = continuation }
                return isOpen
            }
            if opened {
                continuation.resume(returning: true)
                return
            }
            Task { [weak self] in
                try? await Task.sleep(for: timeout)
                self?.expire(id)
            }
        }
    }

    private func expire(_ id: Int) {
        lock.withLock { waiters.removeValue(forKey: id) }?.resume(returning: false)
    }
}
