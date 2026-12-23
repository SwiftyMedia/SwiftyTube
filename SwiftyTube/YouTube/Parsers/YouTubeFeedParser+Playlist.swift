//
//  YouTubeFeedParser+Playlist.swift
//  SwiftyTube
//
//  Created by 686udjie on 05/12/2026.
//

import Foundation

extension YouTubeFeedParser {
    /// How many videos a playlist page (`VL…` browse) says it has: 923 for
    /// "923 videos". This is YouTube's own total, which can count videos the
    /// page hides (unavailable ones). Reads the sidebar's stats, the older
    /// `playlistHeaderRenderer`, then the newer page header's metadata; nil
    /// when none of them carries a number.
    public static func playlistVideoCount(in json: [String: Any]) -> Int? {
        playlistCountTexts(in: json).lazy.compactMap(leadingCount(in:)).first
    }

    private static func playlistCountTexts(in json: [String: Any]) -> [String] {
        var texts: [String] = []

        // Sidebar: the first stat is "923 videos".
        if let sidebar = json["sidebar"] {
            walk(sidebar) { renderer, key in
                guard key == "playlistSidebarPrimaryInfoRenderer",
                      let first = (renderer["stats"] as? [Any])?.first,
                      let text = InnerTubeDecode.runsTextTolerant(first) else { return }
                texts.append(text)
            }
        }

        // Older header.
        if let header = InnerTubeDecode.dict(at: ["header", "playlistHeaderRenderer"], in: json) {
            if let text = InnerTubeDecode.runsTextTolerant(header["numVideosText"]) {
                texts.append(text)
            }
            if let first = (header["stats"] as? [Any])?.first,
               let text = InnerTubeDecode.runsTextTolerant(first) {
                texts.append(text)
            }
        }

        // Newer header: one metadata part reads "182 videos".
        let rows = InnerTubeDecode.array(at: [
            "header", "pageHeaderRenderer", "content", "pageHeaderViewModel",
            "metadata", "contentMetadataViewModel", "metadataRows"
        ], in: json) ?? []
        for row in rows {
            for part in row["metadataParts"] as? [[String: Any]] ?? [] {
                if let text = InnerTubeDecode.string(at: ["text", "content"], in: part),
                   text.localizedCaseInsensitiveContains("video") {
                    texts.append(text)
                }
            }
        }
        return texts
    }

    /// 1234 from "1,234 videos"; nil when the text doesn't start with a number.
    static func leadingCount(in text: String) -> Int? {
        let separators: Set<Character> = [",", ".", "\u{00A0}", "\u{202F}"]
        let prefix = text.trimmingCharacters(in: .whitespaces)
            .prefix { $0.isNumber || separators.contains($0) }
        let digits = prefix.filter(\.isNumber)
        return digits.isEmpty ? nil : Int(digits)
    }
}

public extension YouTubeFeedParser {
    /// The playlist's name from its `VL…` browse page, for one opened from a bare link
    static func playlistTitle(in json: [String: Any]) -> String? {
        InnerTubeDecode.string(at: ["metadata", "playlistMetadataRenderer", "title"], in: json)
            ?? InnerTubeDecode.string(at: ["header", "pageHeaderRenderer", "pageTitle"], in: json)
    }
}
