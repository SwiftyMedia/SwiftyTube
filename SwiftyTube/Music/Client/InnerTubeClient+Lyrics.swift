//
//  InnerTubeClient+Lyrics.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation

public extension YouTubeClient {
    /// The YouTube Music iOS app; only its lyrics pages can carry timing
    static let iOSMusic = YouTubeClient(
        clientName: "IOS_MUSIC",
        clientVersion: "7.27.0",
        clientId: 26,
        userAgent: "com.google.ios.youtubemusic/7.27.0 (iPhone16,2; U; CPU iOS 18_1_0 like Mac OS X;)",
        includeUserAgentInContext: true,
        osName: "iPhone",
        osVersion: "18.1.0.22B83",
        deviceMake: "Apple",
        deviceModel: "iPhone16,2",
        platform: "MOBILE"
    )
}

/// A song's lyrics from YouTube Music's Lyrics tab
public struct YouTubeMusicLyrics: Sendable, Hashable {
    public struct Line: Sendable, Hashable {
        public let text: String
        public let start: TimeInterval
        public let end: TimeInterval
    }

    public let text: String
    /// Timed lines, empty when YouTube Music only has plain lyrics
    public let lines: [Line]
    /// Who supplied them, such as "Source: Musixmatch"
    public let source: String?

    public var isSynced: Bool { !lines.isEmpty }
}

public extension InnerTubeClient {
    /// The song's lyrics, timed when YouTube Music has timing; nil when the song has none
    func youTubeMusicLyrics(videoId: String) async throws -> YouTubeMusicLyrics? {
        let watch = try await next(videoId: videoId, client: .webRemix)
        guard let browseId = YouTubeMusicLyricsParser.lyricsBrowseId(in: watch) else { return nil }
        // The iOS page also has the lines when it has no timing; the web page is the fallback if it's refused
        if let page = try? await browse(browseId: browseId, client: .iOSMusic),
           let lyrics = YouTubeMusicLyricsParser.appLyrics(in: page) {
            return lyrics
        }
        return YouTubeMusicLyricsParser.plainLyrics(in: try await browse(browseId: browseId, client: .webRemix))
    }
}

/// Reads the Lyrics tab of a `/next` response and the lyrics pages it leads to
public enum YouTubeMusicLyricsParser: Sendable {
    /// The `MPLY…` browse id; songs without lyrics have the tab but marked unselectable
    public static func lyricsBrowseId(in next: [String: Any]) -> String? {
        objects(named: "tabRenderer", in: next).lazy.compactMap { tab -> String? in
            guard tab["unselectable"] as? Bool != true,
                  let browseId = InnerTubeDecode.string(at: ["endpoint", "browseEndpoint", "browseId"], in: tab),
                  browseId.hasPrefix("MPLY") else { return nil }
            return browseId
        }.first
    }

    /// Plain lyrics from the web page's description shelf
    public static func plainLyrics(in page: [String: Any]) -> YouTubeMusicLyrics? {
        guard let shelf = objects(named: "musicDescriptionShelfRenderer", in: page).first,
              let text = InnerTubeJSON.runsText(shelf["description"] as? [String: Any]), !text.isEmpty else { return nil }
        return YouTubeMusicLyrics(text: text, lines: [], source: InnerTubeJSON.runsText(shelf["footer"] as? [String: Any]))
    }

    /// Lyrics from the iOS app's `timedLyricsModel`: its timed lines, or plain text when no line has timing
    public static func appLyrics(in page: [String: Any]) -> YouTubeMusicLyrics? {
        guard let model = objects(named: "timedLyricsModel", in: page).first,
              let data = model["lyricsData"] as? [String: Any] else { return nil }
        let entries = data["timedLyricsData"] as? [[String: Any]] ?? []
        let source = data["sourceMessage"] as? String
        let lines = entries.compactMap { line -> YouTubeMusicLyrics.Line? in
            guard let text = line["lyricLine"] as? String,
                  let cue = line["cueRange"] as? [String: Any],
                  let start = milliseconds(cue["startTimeMilliseconds"]),
                  let end = milliseconds(cue["endTimeMilliseconds"]) else { return nil }
            return YouTubeMusicLyrics.Line(text: text, start: start, end: end)
        }
        if !lines.isEmpty {
            return YouTubeMusicLyrics(text: lines.map(\.text).joined(separator: "\n"), lines: lines, source: source)
        }
        // Guests get `staticLayout` pages: the same lines with no cues
        let text = entries.compactMap { $0["lyricLine"] as? String }.joined(separator: "\n")
        return text.isEmpty ? nil : YouTubeMusicLyrics(text: text, lines: [], source: source)
    }

    /// Milliseconds sent as a string or a number, in seconds
    private static func milliseconds(_ value: Any?) -> TimeInterval? {
        let millis = (value as? String).flatMap(Double.init) ?? (value as? NSNumber)?.doubleValue
        return millis.map { $0 / 1000 }
    }

    /// Every object stored under `key` anywhere in the tree
    private static func objects(named key: String, in value: Any) -> [[String: Any]] {
        var found: [[String: Any]] = []
        var stack: [Any] = [value]
        while let next = stack.popLast() {
            if let dict = next as? [String: Any] {
                if let match = dict[key] as? [String: Any] { found.append(match) }
                stack.append(contentsOf: dict.values)
            } else if let array = next as? [Any] {
                stack.append(contentsOf: array)
            }
        }
        return found
    }
}
