//
//  UploadedLibraryParser.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation

/// Parses the uploaded songs browse page and its continuations
public enum UploadedLibraryParser: Sendable {
    /// Song rows of the uploaded songs page, first page or continuation
    public static func songs(in page: JSONNode) -> [UploadedSong] {
        (shelves(in: page).flatMap(items) + appendedItems(in: page)).compactMap(song)
    }

    /// The next page's token, from either continuation style
    public static func continuationToken(in page: JSONNode) -> String? {
        for shelf in shelves(in: page) {
            if let token = shelf.nextContinuation ?? items(shelf).lazy.compactMap(continuationItemToken).first { return token }
        }
        return appendedItems(in: page).lazy.compactMap(continuationItemToken).first
    }
}

// MARK: - Rows

extension UploadedLibraryParser {
    /// Shelves under `contents` and `continuationContents`
    private static func shelves(in page: JSONNode) -> [JSONNode] {
        var shelves: [JSONNode] = []
        page["contents"]?.forEach(["musicShelfRenderer", "musicPlaylistShelfRenderer"]) { shelf, _ in
            shelves.append(shelf)
            return true
        }
        let next = page["continuationContents"]
        return shelves + [next?["musicShelfContinuation"], next?["musicPlaylistShelfContinuation"]].compactMap { $0 }
    }

    private static func items(_ shelf: JSONNode) -> [JSONNode] {
        Array((shelf["contents"] ?? shelf["items"]).elements)
    }

    /// Items from `onResponseReceivedActions` continuations
    private static func appendedItems(in page: JSONNode) -> [JSONNode] {
        page["onResponseReceivedActions"].elements.flatMap {
            Array($0.at("appendContinuationItemsAction", "continuationItems").elements)
        }
    }

    private static func continuationItemToken(_ item: JSONNode) -> String? {
        item.at("continuationItemRenderer", "continuationEndpoint", "continuationCommand", "token")?.string
    }

    /// One uploaded song row; nil for the shuffle row and non-song rows
    static func song(from item: JSONNode) -> UploadedSong? {
        guard let row = item["musicResponsiveListItemRenderer"],
              // The "Shuffle all" row has no menu
              row["menu"] != nil,
              let videoId = videoId(in: row),
              let title = row.flexColumn(0)?.text else { return nil }
        let length = row["fixedColumns"].elements.first?.at("musicResponsiveListItemFixedColumnRenderer", "text")?.text
        return UploadedSong(
            videoId: videoId,
            entityId: row.first("musicDeletePrivatelyOwnedEntityCommand")?["entityId"]?.string,
            title: title,
            artists: names(in: row.flexColumn(1)),
            album: names(in: row.flexColumn(2)).first,
            duration: length.flatMap { DurationFormat.parseClock($0.trimmingCharacters(in: .whitespaces)) } ?? 0,
            thumbnailUrl: row.at("thumbnail", "musicThumbnailRenderer")?.thumbnailURL
        )
    }

    /// Video id from the queue-add command, the row data or a play endpoint
    private static func videoId(in row: JSONNode) -> String? {
        row.first("queueAddEndpoint")?.at("queueTarget", "videoId")?.string
            ?? row.at("playlistItemData", "videoId")?.string
            ?? row.at("navigationEndpoint", "watchEndpoint", "videoId")?.string
            ?? row.first("watchEndpoint")?["videoId"]?.string
    }

    /// Run texts, separators left out
    private static func names(in text: JSONNode?) -> [String] {
        let separators: Set<String> = ["", "•", "·", "&", ",", "and"]
        return (text?["runs"]).elements
            .compactMap { $0["text"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !separators.contains($0.lowercased()) }
    }
}
