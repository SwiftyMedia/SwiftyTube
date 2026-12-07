//
//  JSCipherEngineTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 06/12/2026.
//

import Foundation
import SwiftyJS
import Testing

@testable import SwiftyTube

/// A miniature player shaped like YouTube's (IIFE over `_yt_player`,
/// dispatcher signature, URL class rewriting `n`, the `alr` assembly line).
private enum MiniPlayer {
    static let hash = "feedf00d"
    static let source = #"""
    var _yt_player={};(function(g){var window=this;
    var Hx={rev:function(a){a.reverse()},sp:function(a,b){a.splice(0,b)}};
    var Ea=function(a,b,c){if(a===8&&b===1544){c=c.split("");Hx.rev(c);Hx.sp(c,2);return c.join("")}throw Error("dispatch")};
    var Fa=function(a,b,c){return decodeURIComponent(c)};
    g.Ca=function(a,b){this.p={};(a.split("?")[1]||"").split("&").forEach(function(x){var kv=x.split("=");this.p[kv[0]]=kv[1]},this);
    if(b&&this.p.n)this.p.n=this.p.n.split("").reverse().join("")+"x"};
    g.Ca.prototype.get=function(k){return this.p[k]};g.Ca.prototype.set=function(k,v){this.p[k]=v};
    var aQ=function(a,b,c){a=new g.Ca(a,!0);a.set("alr","yes");c&&(c=Ea(8,1544,Fa(1,7463,c)),a.set(b,c));return a};
    var cfg={signatureTimestamp:20788,host:document.location.hostname};
    })(_yt_player);
    """#

    static func decipher(_ input: String) -> String {
        String(input.reversed().dropFirst(2))
    }

    /// A fetcher whose fresh disk cache already holds the mini player, and a
    /// config store that cannot reach the network.
    struct Fixtures {
        let fetcher: PlayerJsFetcher
        let configStore: PlayerConfigStore
        let dir: URL
    }

    /// Loads, but has no signature function and no URL class.
    static let brokenHash = "badc0de1"
    static let brokenSource = "var _yt_player={};(function(g){var cfg={signatureTimestamp:1};})(_yt_player);"

    static let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
    static let signature = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghij="

    /// A `signatureCipher` for a googlevideo URL carrying `n=abcdef`.
    static func cipher() -> String {
        let base = "https://rr1---sn-x.googlevideo.com/videoplayback?expire=1&n=abcdef&itag=140"
        return "s=\(signature.addingPercentEncoding(withAllowedCharacters: allowed)!)&sp=sig" +
            "&url=\(base.addingPercentEncoding(withAllowedCharacters: allowed)!)"
    }

    static var signedURL: String {
        let expectedSig = decipher(signature).addingPercentEncoding(withAllowedCharacters: allowed)!
        return "https://rr1---sn-x.googlevideo.com/videoplayback?expire=1&n=fedcbax&itag=140&sig=\(expectedSig)"
    }

    static func fixtures(source: String = source, hash: String = hash) throws -> Fixtures {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("swiftyjs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try source.write(to: dir.appendingPathComponent("player_\(hash).js"), atomically: true, encoding: .utf8)
        try "\(hash)\n\(Date().timeIntervalSince1970)".write(
            to: dir.appendingPathComponent("current_hash.txt"), atomically: true, encoding: .utf8
        )
        let configStore = PlayerConfigStore(remoteURL: URL(string: "http://127.0.0.1:9/player_configs.json")!)
        return Fixtures(fetcher: PlayerJsFetcher(cacheDirectory: dir, configStore: configStore), configStore: configStore, dir: dir)
    }
}

@Suite("JSCipherEngine")
struct JSCipherEngineTests {
    @Test("Signs a signatureCipher and rewrites n without a WebView")
    func signsCipher() async throws {
        let fixtures = try MiniPlayer.fixtures()
        defer { try? FileManager.default.removeItem(at: fixtures.dir) }
        let engine = JSCipherEngine(fetcher: fixtures.fetcher, configStore: fixtures.configStore, store: PlayerProgramStore())

        let url = try await engine.resolveCipherURL(cipherText: MiniPlayer.cipher())
        #expect(url == MiniPlayer.signedURL)

        let program = try await engine.program()
        #expect(program.report.signatureSource == .landmark)
        #expect(program.report.nClass == "Ca")
    }

    @Test("Executor signs through SwiftyJS")
    func executorUsesSwiftyJS() async throws {
        let fixtures = try MiniPlayer.fixtures()
        defer { try? FileManager.default.removeItem(at: fixtures.dir) }
        let executor = Self.executor(fixtures)
        #expect(try await executor.resolveCipherURL(cipherText: MiniPlayer.cipher()) == MiniPlayer.signedURL)
        let nOnly = try await executor.resolveCipherURL(cipherText: "url=https%3A%2F%2Fh%2Fvideoplayback%3Fn%3Dqwerty")
        #expect(nOnly == "https://h/videoplayback?n=ytrewqx")
    }

    @Test("A ciphered format resolves through StreamFallback with no WebView")
    func formatResolvesThroughFallback() async throws {
        let fixtures = try MiniPlayer.fixtures()
        defer { try? FileManager.default.removeItem(at: fixtures.dir) }
        let executor = Self.executor(fixtures)
        let providers = StreamResolveProviders(
            cipherURL: { cipherText, _ in try await executor.resolveCipherURL(cipherText: cipherText) },
            playerJs: { try await fixtures.fetcher.getPlayerJs() }
        )
        let json = try JSONSerialization.data(withJSONObject: [
            "itag": 140, "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"", "signatureCipher": MiniPlayer.cipher()
        ])
        let format = try JSONDecoder().decode(Format.self, from: json)
        #expect(try await StreamFallback.resolveFormatURL(format, providers: providers) == MiniPlayer.signedURL)
    }

    @Test("A player SwiftyJS cannot use fails fast with its own error")
    func brokenPlayerFailsFast() async throws {
        let fixtures = try MiniPlayer.fixtures(source: MiniPlayer.brokenSource, hash: MiniPlayer.brokenHash)
        defer { try? FileManager.default.removeItem(at: fixtures.dir) }
        let executor = Self.executor(fixtures)
        let clock = ContinuousClock()
        let start = clock.now
        // No WebView behind it: the SwiftyJS error reaches the caller, so the
        // fallback chain can move on to the next client right away.
        await #expect(throws: PlayerProgramError.self) {
            try await executor.resolveCipherURL(cipherText: MiniPlayer.cipher())
        }
        // The failed compile is remembered, so a retry does not recompile.
        await #expect(throws: PlayerProgramError.self) {
            try await executor.resolveCipherURL(cipherText: MiniPlayer.cipher())
        }
        #expect(clock.now - start < .seconds(2))
    }

    @Test("A player without a signature function rejects ciphers but still rewrites n")
    func missingSignatureFunction() async throws {
        let nOnlySource = MiniPlayer.source.replacingOccurrences(
            of: #"c&&(c=Ea(8,1544,Fa(1,7463,c)),a.set(b,c));"#, with: ""
        )
        let fixtures = try MiniPlayer.fixtures(source: nOnlySource, hash: "0da0da01")
        defer { try? FileManager.default.removeItem(at: fixtures.dir) }
        let executor = Self.executor(fixtures)
        await #expect(throws: PlayerProgramError.signatureUnavailable) {
            try await executor.resolveCipherURL(cipherText: MiniPlayer.cipher())
        }
        let nOnly = try await executor.resolveCipherURL(cipherText: "url=https%3A%2F%2Fh%2Fvideoplayback%3Fn%3Dqwerty")
        #expect(nOnly == "https://h/videoplayback?n=ytrewqx")
    }

    @Test("Signature timestamp is read once per player")
    func signatureTimestampMemo() async throws {
        let fixtures = try MiniPlayer.fixtures()
        defer { try? FileManager.default.removeItem(at: fixtures.dir) }
        #expect(try await fixtures.fetcher.getSignatureTimestamp() == 20788)
        #expect(try await fixtures.fetcher.getSignatureTimestamp() == 20788)
        let player = await fixtures.fetcher.cachedPlayer()
        #expect(player?.hash == MiniPlayer.hash)
    }

    @Test("Live providers carry the SwiftyJS prewarm")
    func liveProvidersPrepare() {
        #expect(StreamResolveProviders.live.prepare != nil)
        #expect(StreamResolveProviders.live.cipherURL != nil)
    }

    @Test("Prewarm compiles from the disk cache only")
    func prewarmFromCache() async throws {
        let fixtures = try MiniPlayer.fixtures()
        let configStore = fixtures.configStore
        defer { try? FileManager.default.removeItem(at: fixtures.dir) }
        let store = PlayerProgramStore()
        let engine = JSCipherEngine(fetcher: fixtures.fetcher, configStore: configStore, store: store)
        engine.prewarm()
        let key = MiniPlayer.hash
        var ready = false
        for _ in 0..<200 where !ready {
            ready = await store.cachedProgram(hash: key) != nil
            if !ready { try await Task.sleep(nanoseconds: 10_000_000) }
        }
        #expect(ready)

        // No cached player: prewarm without network does nothing.
        let emptyDir = fixtures.dir.appendingPathComponent("empty")
        let emptyStore = PlayerProgramStore()
        JSCipherEngine(fetcher: PlayerJsFetcher(cacheDirectory: emptyDir, configStore: configStore), configStore: configStore, store: emptyStore)
            .prewarm()
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(await emptyStore.cachedProgram(hash: key) == nil)
    }

    /// An executor over the fixture player with its own program store, so
    /// tests never share compiled players or failure cooldowns.
    private static func executor(_ fixtures: MiniPlayer.Fixtures) -> CipherExecutor {
        CipherExecutor(
            fetcher: fixtures.fetcher,
            engine: JSCipherEngine(fetcher: fixtures.fetcher, configStore: fixtures.configStore, store: PlayerProgramStore())
        )
    }
}
