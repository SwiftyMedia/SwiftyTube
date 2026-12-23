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
        let watch = try await nextNode(videoId: videoId, client: .webRemix)
        guard let browseId = YouTubeMusicLyricsParser.lyricsBrowseId(in: watch) else { return nil }
        // The iOS page also has the lines when it has no timing; the web page is the fallback if it's refused
        if let page = try? await browseNode(browseId: browseId, client: .iOSMusic),
           let lyrics = YouTubeMusicLyricsParser.appLyrics(in: page) {
            return lyrics
        }
        return YouTubeMusicLyricsParser.plainLyrics(in: try await browseNode(browseId: browseId, client: .webRemix))
    }
}

/// Reads the Lyrics tab of a `/next` response and the lyrics pages it leads to
public enum YouTubeMusicLyricsParser: Sendable {
    /// The `MPLY…` browse id; songs without lyrics have the tab but marked unselectable
    public static func lyricsBrowseId(in watch: JSONNode) -> String? {
        func browseId(_ tab: JSONNode) -> String? { tab.at("endpoint", "browseEndpoint", "browseId")?.string }
        return watch.first("tabRenderer") {
            $0["unselectable"]?.bool != true && browseId($0)?.hasPrefix("MPLY") == true
        }.flatMap(browseId)
    }

    /// Plain lyrics from the web page's description shelf
    public static func plainLyrics(in page: JSONNode) -> YouTubeMusicLyrics? {
        guard let shelf = page.first("musicDescriptionShelfRenderer"), let text = shelf["description"]?.text else { return nil }
        return YouTubeMusicLyrics(text: text, lines: [], source: shelf["footer"]?.text)
    }

    /// Lyrics from the iOS app's `timedLyricsModel`: its timed lines, or plain text when no line has timing
    public static func appLyrics(in page: JSONNode) -> YouTubeMusicLyrics? {
        guard let data = page.first("timedLyricsModel")?["lyricsData"] else { return nil }
        let source = data["sourceMessage"]?.string
        var texts: [String] = []
        var lines: [YouTubeMusicLyrics.Line] = []
        for entry in data["timedLyricsData"].elements {
            guard let text = entry["lyricLine"]?.string else { continue }
            texts.append(text)
            if let start = seconds(entry.at("cueRange", "startTimeMilliseconds")),
               let end = seconds(entry.at("cueRange", "endTimeMilliseconds")) {
                lines.append(YouTubeMusicLyrics.Line(text: text, start: start, end: end))
            }
        }
        if !lines.isEmpty {
            return YouTubeMusicLyrics(text: lines.map(\.text).joined(separator: "\n"), lines: lines, source: source)
        }
        // Guests get `staticLayout` pages: the same lines with no cues
        let text = texts.joined(separator: "\n")
        return text.isEmpty ? nil : YouTubeMusicLyrics(text: text, lines: [], source: source)
    }

    /// Milliseconds sent as a string or a number, in seconds
    private static func seconds(_ milliseconds: JSONNode?) -> TimeInterval? {
        (milliseconds?.double ?? milliseconds?.string.flatMap(Double.init)).map { $0 / 1000 }
    }
}
