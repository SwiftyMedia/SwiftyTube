//
//  YouTubeMusicArtistParser.swift
//  SwiftyTube
//
//  Created by 686udjie on 20/11/2026.
//

import Foundation

/// Parses artist metadata returned by a YouTube Music `browse` response.
public enum YouTubeMusicArtistParser: Sendable {
    /// Returns the artist biography from the YouTube Music description shelf.
    ///
    /// YouTube Music has shipped both the classic
    /// `musicDescriptionShelfRenderer` shape and newer view-model based
    /// descriptions. Only known description renderers are considered so an
    /// unrelated page description cannot be mistaken for the artist bio.
    public static func biography(in page: JSONNode) -> String? {
        var biography: String?
        page.forEach(["musicDescriptionShelfRenderer", "descriptionShelfRenderer"]) { shelf, _ in
            biography = descriptionText(in: shelf)
            return biography == nil
        }
        let text = biography?.trimmingCharacters(in: .whitespacesAndNewlines)
        return text?.isEmpty == false ? text : nil
    }

    private static func descriptionText(in shelf: JSONNode) -> String? {
        shelf["description"]?.text
            ?? shelf["descriptionText"]?.text
            ?? shelf.at("description", "descriptionPreviewViewModel", "description", "content")?.string
            ?? shelf.at("descriptionPreviewViewModel", "description", "content")?.string
    }
}
