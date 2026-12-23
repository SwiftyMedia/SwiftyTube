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
    public static func playlistVideoCount(in page: JSONNode) -> Int? {
        playlistCountTexts(in: page).lazy.compactMap(leadingCount(in:)).first
    }

    private static func playlistCountTexts(in page: JSONNode) -> [String] {
        var texts: [String?] = []

        // Sidebar: the first stat is "923 videos".
        page["sidebar"]?.forEach(["playlistSidebarPrimaryInfoRenderer"]) { info, _ in
            texts.append(info["stats"].elements.first?.text)
            return true
        }

        // Older header.
        let header = page.at("header", "playlistHeaderRenderer")
        texts.append(header?["numVideosText"]?.text)
        texts.append((header?["stats"]).elements.first?.text)

        // Newer header: one metadata part reads "182 videos".
        let rows = page.at(
            "header", "pageHeaderRenderer", "content", "pageHeaderViewModel",
            "metadata", "contentMetadataViewModel", "metadataRows"
        )
        for row in rows.elements {
            for part in row["metadataParts"].elements {
                if let text = part.at("text", "content")?.string, text.localizedCaseInsensitiveContains("video") {
                    texts.append(text)
                }
            }
        }
        return texts.compactMap { $0 }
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
    static func playlistTitle(in page: JSONNode) -> String? {
        page.at("metadata", "playlistMetadataRenderer", "title")?.string
            ?? page.at("header", "pageHeaderRenderer", "pageTitle")?.string
    }
}
