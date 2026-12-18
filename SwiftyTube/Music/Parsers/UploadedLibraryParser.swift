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
    public static func songs(in json: [String: Any]) -> [UploadedSong] {
        rows(in: json).compactMap(song(from:))
    }

    /// The next page's token, from either continuation style
    public static func continuationToken(in json: [String: Any]) -> String? {
        for shelf in shelves(in: json) {
            if let token = InnerTubeDecode.continuationToken(in: shelf) { return token }
            let items = (shelf["contents"] as? [[String: Any]]) ?? (shelf["items"] as? [[String: Any]]) ?? []
            if let token = items.lazy.compactMap(continuationItemToken).first { return token }
        }
        return appendedItems(in: json).lazy.compactMap(continuationItemToken).first
    }
}

// MARK: - Rows

extension UploadedLibraryParser {
    /// Row and tile dicts in page order, unwrapped from every known shelf
    static func rows(in json: [String: Any]) -> [[String: Any]] {
        var rows: [[String: Any]] = []
        for shelf in shelves(in: json) {
            rows += (shelf["contents"] as? [[String: Any]]) ?? (shelf["items"] as? [[String: Any]]) ?? []
        }
        rows += appendedItems(in: json)
        return rows
    }

    /// Shelf renderers under `contents` and `continuationContents`
    private static func shelves(in json: [String: Any]) -> [[String: Any]] {
        let shelfKeys = ["musicShelfRenderer", "musicPlaylistShelfRenderer"]
        var shelves: [[String: Any]] = []
        if let contents = json["contents"] {
            for key in shelfKeys { shelves += findAll(key, in: contents) }
        }
        if let continuation = json["continuationContents"] as? [String: Any] {
            for key in ["musicShelfContinuation", "musicPlaylistShelfContinuation"] {
                if let shelf = continuation[key] as? [String: Any] { shelves.append(shelf) }
            }
        }
        return shelves
    }

    /// Items from `onResponseReceivedActions` continuations
    private static func appendedItems(in json: [String: Any]) -> [[String: Any]] {
        guard let actions = json["onResponseReceivedActions"] as? [[String: Any]] else { return [] }
        return actions.flatMap { action -> [[String: Any]] in
            let append = action["appendContinuationItemsAction"] as? [String: Any]
            return (append?["continuationItems"] as? [[String: Any]]) ?? []
        }
    }

    private static func continuationItemToken(_ item: [String: Any]) -> String? {
        guard let renderer = item["continuationItemRenderer"] as? [String: Any] else { return nil }
        return InnerTubeDecode.string(at: ["continuationEndpoint", "continuationCommand", "token"], in: renderer)
    }

    /// Every dict stored under `key`, depth first
    static func findAll(_ key: String, in value: Any) -> [[String: Any]] {
        var found: [[String: Any]] = []
        func walk(_ node: Any) {
            if let dict = node as? [String: Any] {
                for (childKey, child) in dict {
                    if childKey == key, let match = child as? [String: Any] {
                        found.append(match)
                    } else {
                        walk(child)
                    }
                }
            } else if let array = node as? [Any] {
                array.forEach(walk)
            }
        }
        walk(value)
        return found
    }

    static func findFirst(_ key: String, in value: Any) -> [String: Any]? {
        if let dict = value as? [String: Any] {
            if let match = dict[key] as? [String: Any] { return match }
            for child in dict.values {
                if let match = findFirst(key, in: child) { return match }
            }
        } else if let array = value as? [Any] {
            for child in array {
                if let match = findFirst(key, in: child) { return match }
            }
        }
        return nil
    }
}

// MARK: - Items

extension UploadedLibraryParser {
    /// One uploaded song row; nil for the shuffle row and non-song rows
    static func song(from item: [String: Any]) -> UploadedSong? {
        guard let renderer = item["musicResponsiveListItemRenderer"] as? [String: Any],
              // The "Shuffle all" row has no menu
              renderer["menu"] != nil,
              let videoId = videoId(in: renderer),
              let title = InnerTubeJSON.runsText(flexColumnText(renderer, index: 0)), !title.isEmpty else { return nil }
        let durationText = InnerTubeJSON.runsText(fixedColumnText(renderer, index: 0)) ?? ""
        return UploadedSong(
            videoId: videoId,
            entityId: findFirst("musicDeletePrivatelyOwnedEntityCommand", in: renderer)?["entityId"] as? String,
            title: title,
            artists: names(in: flexColumnText(renderer, index: 1)),
            album: names(in: flexColumnText(renderer, index: 2)).first,
            duration: DurationFormat.parseClock(durationText.trimmingCharacters(in: .whitespaces)) ?? 0,
            thumbnailUrl: thumbnailURL(renderer)
        )
    }
}

// MARK: - Fields

extension UploadedLibraryParser {
    private static func flexColumnText(_ renderer: [String: Any], index: Int) -> [String: Any]? {
        guard let columns = renderer["flexColumns"] as? [[String: Any]], columns.indices.contains(index) else { return nil }
        let column = columns[index]
        let flex = (column["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any])
            ?? (column["musicResponsiveListItemColumnRenderer"] as? [String: Any])
        return flex?["text"] as? [String: Any]
    }

    private static func fixedColumnText(_ renderer: [String: Any], index: Int) -> [String: Any]? {
        guard let columns = renderer["fixedColumns"] as? [[String: Any]], columns.indices.contains(index) else { return nil }
        return (columns[index]["musicResponsiveListItemFixedColumnRenderer"] as? [String: Any])?["text"] as? [String: Any]
    }

    /// Video id from the queue-add command, the row data or a play endpoint
    private static func videoId(in renderer: [String: Any]) -> String? {
        if let target = findFirst("queueAddEndpoint", in: renderer)?["queueTarget"] as? [String: Any],
           let id = target["videoId"] as? String { return id }
        if let id = (renderer["playlistItemData"] as? [String: Any])?["videoId"] as? String { return id }
        if let id = InnerTubeDecode.string(at: ["navigationEndpoint", "watchEndpoint", "videoId"], in: renderer) { return id }
        return findFirst("watchEndpoint", in: renderer)?["videoId"] as? String
    }

    private static func thumbnailURL(_ renderer: [String: Any]) -> String? {
        let thumbnails = InnerTubeDecode.array(at: ["thumbnail", "musicThumbnailRenderer", "thumbnail", "thumbnails"], in: renderer)
        return InnerTubeJSON.lastThumbnailURL(thumbnails)
    }

    /// Run texts, separators left out
    private static func names(in text: [String: Any]?) -> [String] {
        let separators: Set<String> = ["", "•", "·", "&", ",", "and"]
        return InnerTubeJSON.rawRuns(text).compactMap { run in
            guard let name = (run["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !separators.contains(name.lowercased()) else { return nil }
            return name
        }
    }
}
