//
//  LiveStreamResolveTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 21/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

/// Answers `/player` for a live stream, and its HLS manifest
private final class StubLivePlayer: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var sendsManifest = true

    static func reset(sendsManifest: Bool) {
        lock.withLock { self.sendsManifest = sendsManifest }
    }

    static let manifestURL = "https://manifest.stub.test/api/manifest/hls_variant/id/live/file/index.m3u8"

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let sendsManifest = Self.lock.withLock { Self.sendsManifest }
        let body: String
        if url.host == "manifest.stub.test" {
            body = """
            #EXTM3U
            #EXT-X-MEDIA:URI="https://manifest.stub.test/audio/233/index.m3u8",TYPE=AUDIO,GROUP-ID="233",NAME="Default",DEFAULT=YES
            #EXT-X-MEDIA:URI="https://manifest.stub.test/audio/234/index.m3u8",TYPE=AUDIO,GROUP-ID="234",NAME="Default",DEFAULT=YES
            #EXT-X-STREAM-INF:BANDWIDTH=507418,CODECS="avc1.4D4015,mp4a.40.5",RESOLUTION=426x240,AUDIO="233"
            https://manifest.stub.test/video/240/index.m3u8
            #EXT-X-STREAM-INF:BANDWIDTH=4561186,CODECS="avc1.640028,mp4a.40.2",RESOLUTION=1920x1080,AUDIO="234"
            https://manifest.stub.test/video/1080/index.m3u8
            """
        } else {
            let manifest = sendsManifest ? #","hlsManifestUrl":"\#(Self.manifestURL)""# : ""
            // A live answer: adaptive URLs with no length, and no duration
            body = """
            {"playabilityStatus":{"status":"OK"},
             "streamingData":{"expiresInSeconds":"21540"\(manifest),"adaptiveFormats":[
               {"itag":140,"url":"https://stub.test/140","mimeType":"audio/mp4; codecs=\\"mp4a.40.2\\"","bitrate":144000},
               {"itag":137,"url":"https://stub.test/137","mimeType":"video/mp4; codecs=\\"avc1.640028\\"","width":1920,"height":1080}]},
             "videoDetails":{"videoId":"liveStation","title":"24/7 Station","author":"Artist","lengthSeconds":"0","isLive":true,"isLiveContent":true}}
            """
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: Data(body.utf8))
        client.urlProtocolDidFinishLoading(self)
    }
}

@Suite("Live stream resolve", .serialized)
struct LiveStreamResolveTests {
    private func resolve(sendsManifest: Bool = true, configure: (inout StreamResolveOptions) -> Void = { _ in }) async throws -> PlaybackResult {
        StubLivePlayer.reset(sendsManifest: sendsManifest)
        let innerTube = InnerTubeClient(
            config: .music, auth: AuthState(visitorData: "Cgt2aXNpdG9y"), protocolClasses: [StubLivePlayer.self]
        )
        var options = StreamResolveOptions.default
        configure(&options)
        return try await StreamResolver.resolve(videoId: "liveStation", client: .visionOS, using: innerTube, options: options)
    }

    @Test("A live stream plays its HLS audio rendition, not an adaptive URL that ends after one segment")
    func playsAudioRendition() async throws {
        let result = try await resolve()
        #expect(result.streamUrl == "https://manifest.stub.test/audio/234/index.m3u8")
        #expect(result.mimeType.contains("mp4a.40.2"))
        #expect(result.duration == nil)
        #expect(result.isLive)
        #expect(result.title == "24/7 Station")
        // Video mode gets the whole manifest
        #expect(result.muxedStreamUrl == StubLivePlayer.manifestURL)
    }

    @Test("Asking for video plays the whole manifest")
    func videoPlaysManifest() async throws {
        let result = try await resolve { $0.preferVideo = true }
        #expect(result.streamUrl == StubLivePlayer.manifestURL)
    }

    @Test("A client without a manifest fails, so the chain moves on")
    func noManifestFails() async {
        await #expect(throws: StreamError.self) { try await resolve(sendsManifest: false) }
    }

    @Test("Live streams can't be downloaded")
    func noDownload() async {
        await #expect(throws: StreamError.self) { try await resolve { $0.forDownload = true } }
    }
}
