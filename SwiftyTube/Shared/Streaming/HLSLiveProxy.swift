//
//  HLSLiveProxy.swift
//  SwiftyTube
//
//  Created by 686udjie on 12/12/2026.
//

import Foundation
import Network

/// Serves a live HLS stream to a local player such as mpv, so it plays without stalling. YouTube's
/// 1 s segment streams list an hour of segments (about 5 MB) that FFmpeg reloads every second, and
/// FFmpeg fetches one segment at a time, slower than real time on many connections. The proxy hands
/// the player only the stretch it is playing and fetches the next segments in parallel ahead of it
public actor HLSLiveProxy {
    public static let shared = HLSLiveProxy()

    /// One rendition's media playlist (the video variant, or an audio group)
    private final class Rendition {
        let upstream: URL
        var playlist: HLSMediaPlaylist?
        var fetchedAt = Date.distantPast
        var refresh: Task<Void, Never>?
        /// The newest segment the player asked for
        var lastRequested: Int?
        var segments: [Int: Task<Data, Error>] = [:]

        init(upstream: URL) {
            self.upstream = upstream
        }
    }

    private struct Stream {
        let id: Int
        /// The multivariant playlist with media playlist URIs pointing here
        let multivariant: String
        let renditions: [Rendition]
        /// The first segment of the first window
        var start: Int
    }

    private let session: URLSession
    private let queue = DispatchQueue(label: "SwiftyTube.HLSLiveProxy")
    private var listener: NWListener?
    private var port: UInt16?
    private var stream: Stream?
    private var nextStreamId = 1

    public init(session: URLSession = .shared) {
        self.session = session
    }

    /// Starts serving `multivariant` (absolute URIs, one variant is best) from `seconds` behind live.
    /// Returns the local URL to play and the stream's rewind window
    public func load(multivariant: String, baseURL: URL, behindLive seconds: Double) async throws -> (url: URL, window: HLSLiveWindow?) {
        let port = try await startListening()
        stop()
        let id = nextStreamId
        nextStreamId += 1

        // Point each media playlist URI at this proxy
        var renditions: [Rendition] = []
        var lines: [String] = []
        for rawLine in multivariant.split(whereSeparator: \.isNewline) {
            var line = String(rawLine)
            if line.hasPrefix("#EXT-X-MEDIA:"), let range = line.range(of: #"URI="[^"]*""#, options: .regularExpression) {
                let uri = String(line[range].dropFirst(5).dropLast())
                if let url = URL(string: uri, relativeTo: baseURL)?.absoluteURL {
                    line.replaceSubrange(range, with: "URI=\"/s\(id)/\(renditions.count).m3u8\"")
                    renditions.append(Rendition(upstream: url))
                }
            } else if !line.hasPrefix("#"), !line.isEmpty, let url = URL(string: line, relativeTo: baseURL)?.absoluteURL {
                line = "/s\(id)/\(renditions.count).m3u8"
                renditions.append(Rendition(upstream: url))
            }
            lines.append(line)
        }
        guard !renditions.isEmpty else { throw StreamError.noSuitableFormat }

        // Read every media playlist once, so the window can start where asked
        await withTaskGroup(of: Void.self) { group in
            for rendition in renditions {
                group.addTask { await self.refresh(rendition) }
            }
        }
        // The video variant comes last in the playlist; it sets the start for all, so audio lines up
        guard let video = renditions.last?.playlist else { throw StreamError.noSuitableFormat }
        stream = Stream(
            id: id,
            multivariant: lines.joined(separator: "\n") + "\n",
            renditions: renditions,
            start: video.sequence(behindLive: seconds)
        )
        for rendition in renditions {
            prefetch(rendition, from: video.sequence(behindLive: seconds))
        }
        guard let url = URL(string: "http://127.0.0.1:\(port)/s\(id)/master.m3u8") else { throw StreamError.noStreamUrl }
        return (url, video.window)
    }

    /// Plays the loaded stream again from `seconds` behind live, under a new URL so the old player's requests stop
    public func restart(behindLive seconds: Double) -> URL? {
        guard let current = stream, let port, let video = current.renditions.last?.playlist else { return nil }
        let id = nextStreamId
        nextStreamId += 1
        let start = video.sequence(behindLive: seconds)
        for rendition in current.renditions {
            rendition.segments.values.forEach { $0.cancel() }
            rendition.segments = [:]
            rendition.lastRequested = nil
            prefetch(rendition, from: start)
        }
        stream = Stream(
            id: id,
            multivariant: current.multivariant.replacingOccurrences(of: "/s\(current.id)/", with: "/s\(id)/"),
            renditions: current.renditions,
            start: start
        )
        return URL(string: "http://127.0.0.1:\(port)/s\(id)/master.m3u8")
    }

    /// Stops fetching for the current stream; its URLs answer 404 from now on
    public func stop() {
        for rendition in stream?.renditions ?? [] {
            rendition.refresh?.cancel()
            rendition.segments.values.forEach { $0.cancel() }
        }
        stream = nil
    }

    // MARK: - Fetching

    /// Segments to keep in flight ahead of the player: about 10 s, between 3 and 12
    private func depth(for playlist: HLSMediaPlaylist) -> Int {
        let segment = max(playlist.window.segmentSeconds, 0.5)
        return min(12, max(3, Int((10 / segment).rounded(.up))))
    }

    private func refresh(_ rendition: Rendition) async {
        if let running = rendition.refresh {
            await running.value
            return
        }
        let task = Task {
            var request = URLRequest(url: rendition.upstream)
            request.timeoutInterval = 10
            guard let (data, response) = try? await HttpClient.data(for: request, session: session),
                  (200 ... 299).contains(response.statusCode),
                  let text = String(bytes: data, encoding: .utf8),
                  let playlist = HLSMediaPlaylist(text, baseURL: rendition.upstream) else { return }
            rendition.playlist = playlist
            rendition.fetchedAt = .now
        }
        rendition.refresh = task
        await task.value
        rendition.refresh = nil
    }

    /// Refreshes in the background once the playlist is half a segment old; the player gets the copy at hand meanwhile
    private func refreshIfStale(_ rendition: Rendition) {
        guard rendition.refresh == nil, let playlist = rendition.playlist,
              Date.now.timeIntervalSince(rendition.fetchedAt) > playlist.targetDuration / 2 else { return }
        Task {
            await refresh(rendition)
            prefetch(rendition, from: rendition.lastRequested ?? stream?.start ?? 0)
        }
    }

    /// Starts fetching the segments from `first` on that aren't already, and drops the ones played
    private func prefetch(_ rendition: Rendition, from first: Int) {
        guard let playlist = rendition.playlist else { return }
        for key in rendition.segments.keys where key < first - 1 {
            rendition.segments.removeValue(forKey: key)
        }
        let ahead = playlist.segments.filter { $0.sequence >= first }.prefix(depth(for: playlist))
        for segment in ahead where rendition.segments[segment.sequence] == nil {
            rendition.segments[segment.sequence] = Task { [session] in
                try await Self.download(segment.uri, session: session)
            }
        }
    }

    private static func download(_ uri: String, session: URLSession) async throws -> Data {
        guard let url = URL(string: uri) else { throw StreamError.noStreamUrl }
        var lastError: Error = StreamError.noStreamUrl
        for attempt in 0..<3 {
            if attempt > 0 { try await Task.sleep(for: .milliseconds(300 * attempt)) }
            do {
                var request = URLRequest(url: url)
                request.timeoutInterval = 10
                let (data, response) = try await HttpClient.data(for: request, session: session)
                if (200 ... 299).contains(response.statusCode) { return data }
                lastError = StreamError.validationFailed("Segment HTTP \(response.statusCode)")
            } catch {
                if Task.isCancelled { throw error }
                lastError = error
            }
        }
        throw lastError
    }

    // MARK: - Serving

    private enum Reply {
        case playlist(String)
        case segment(Data)
        case notFound

        var bytes: Data {
            let body: Data
            let head: String
            switch self {
            case .playlist(let text):
                body = Data(text.utf8)
                head = "200 OK\r\nContent-Type: application/vnd.apple.mpegurl"
            case .segment(let data):
                body = data
                head = "200 OK\r\nContent-Type: video/mp2t"
            case .notFound:
                body = Data()
                head = "404 Not Found"
            }
            return Data("HTTP/1.1 \(head)\r\nContent-Length: \(body.count)\r\nConnection: keep-alive\r\n\r\n".utf8) + body
        }
    }

    private func reply(to path: String) async -> Reply {
        guard let current = stream else { return .notFound }
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count >= 2, parts[0] == "s\(current.id)" else { return .notFound }
        if parts[1] == "master.m3u8" {
            return .playlist(current.multivariant)
        }
        // "/s1/0.m3u8": a media playlist; "/s1/0/123.ts": a segment
        let index = Int(parts[1].replacingOccurrences(of: ".m3u8", with: "")) ?? -1
        guard current.renditions.indices.contains(index) else { return .notFound }
        let rendition = current.renditions[index]
        if parts.count == 2 {
            if rendition.playlist == nil { await refresh(rendition) }
            refreshIfStale(rendition)
            guard let playlist = rendition.playlist else { return .notFound }
            // From just before what the player has read, so the playlist stays small
            let first = rendition.lastRequested.map { $0 - 1 } ?? current.start
            return .playlist(playlist.text(from: first) { "/s\(current.id)/\(index)/\($0.sequence).ts" })
        }
        guard parts.count == 3, let sequence = Int(parts[2].replacingOccurrences(of: ".ts", with: "")) else { return .notFound }
        rendition.lastRequested = max(rendition.lastRequested ?? sequence, sequence)
        prefetch(rendition, from: sequence)
        if rendition.segments[sequence] == nil {
            await refresh(rendition)
            prefetch(rendition, from: sequence)
        }
        guard let task = rendition.segments[sequence], let data = try? await task.value else {
            rendition.segments.removeValue(forKey: sequence)
            return .notFound
        }
        return .segment(data)
    }

    // MARK: - Listening

    private func startListening() async throws -> UInt16 {
        if let port { return port }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            self?.serve(connection)
        }
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            // Answers once: the handler goes as soon as the listener is ready or has failed
            listener.stateUpdateHandler = { [weak listener] state in
                switch state {
                case .ready:
                    listener?.stateUpdateHandler = nil
                    continuation.resume(returning: listener?.port?.rawValue ?? 0)
                case .failed(let error):
                    listener?.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
        self.listener = listener
        self.port = port
        return port
    }

    private nonisolated func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(on: connection, buffer: Data())
    }

    /// Reads one request at a time and answers it, keeping the connection open for the next
    private nonisolated func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return connection.cancel() }
            var buffer = buffer
            if let data { buffer.append(data) }
            guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else {
                if isComplete || error != nil { connection.cancel() } else { self.receive(on: connection, buffer: buffer) }
                return
            }
            let head = String(bytes: buffer[..<end.lowerBound], encoding: .utf8) ?? ""
            let rest = Data(buffer[end.upperBound...])
            let requestLine = head.split(separator: "\r\n").first?.split(separator: " ") ?? []
            let isHead = requestLine.first == "HEAD"
            let path = requestLine.count > 1 ? String(requestLine[1]) : ""
            Task {
                var bytes = await self.reply(to: path).bytes
                if isHead, let headEnd = bytes.range(of: Data("\r\n\r\n".utf8)) {
                    bytes = bytes[..<headEnd.upperBound]
                }
                connection.send(content: bytes, completion: .contentProcessed { error in
                    if error != nil { return connection.cancel() }
                    self.receive(on: connection, buffer: rest)
                })
            }
        }
    }
}
