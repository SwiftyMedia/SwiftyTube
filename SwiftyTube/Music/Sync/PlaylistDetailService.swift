//
//  PlaylistDetailService.swift
//  SwiftyTube
//
//  Created by 686udjie on 09/10/2026.
//

import Foundation

public actor PlaylistDetailService {
    private let client: InnerTubeClient
    private let store: any LibrarySyncStore

    public init(client: InnerTubeClient, store: any LibrarySyncStore) {
        self.client = client
        self.store = store
    }

    /// What the store needs from a row, read as its page arrives
    private struct StoredRow {
        var videoId: String?
        var setVideoId: String?
        var song: ParsedSong?
    }

    public func fetchPlaylist(playlistId: String, maxPages: Int = 100, throwOnTruncation: Bool = false) async throws -> Int {
        let rows = try await fetchRows(playlistId: playlistId, maxPages: maxPages, throwOnTruncation: throwOnTruncation) { row in
            StoredRow(
                videoId: Self.videoId(inRow: row),
                setVideoId: row.at(
                    "musicResponsiveListItemRenderer", "navigationEndpoint", "watchEndpoint", "playlistSetVideoId"
                )?.string,
                song: LibraryBrowseParser.parseSong(row)
            )
        }.rows
        let browseId = Self.requestBrowseId(for: playlistId)
        let existing = try await store.fetchPlaylist(id: playlistId)
        let entity = SyncPlaylist.merging(
            existing: existing,
            id: playlistId,
            browseId: browseId,
            name: "Playlist",
            remoteSongCount: rows.count
        )
        try await store.savePlaylist(entity)

        // Clear existing song mappings and re-insert
        try await store.deleteMapsForPlaylist(playlistId: playlistId)
        var skipped = 0
        for (index, row) in rows.enumerated() {
            guard let videoId = row.videoId else {
                skipped += 1
                continue
            }
            if let song = row.song {
                let existing = try await store.fetchSong(id: videoId)
                let entity = SyncSong.merging(
                    existing: existing,
                    id: videoId,
                    title: song.title,
                    artistName: song.artists.first,
                    albumName: song.album,
                    duration: song.duration,
                    thumbnailUrl: song.thumbnailUrl
                )
                try await store.saveSong(entity)
            }

            try await store.insertMapIgnoringConflicts(SyncPlaylistEntry(
                playlistId: playlistId,
                songId: videoId,
                position: index,
                setVideoId: row.setVideoId
            ))
        }
        if skipped > 0 {
            SwiftyTubeLog.debug("fetchPlaylist \(playlistId): skipped \(skipped)/\(rows.count) rows without video id")
        }
        return rows.count
    }

    /// The header and the songs of every page, each page read as it arrives
    /// - Parameter throwOnTruncation: Throws on a repeated token or the page cap instead of returning some of the songs
    /// - Parameter onPage: Called with each page's songs, to show progress on a long playlist
    /// - Throws: Also when the header lists songs but no page has any, after a second try
    public func playlistPage(
        playlistId: String,
        maxPages: Int = 100,
        throwOnTruncation: Bool = false,
        onPage: (([YouTubeMusicSong]) async -> Void)? = nil
    ) async throws -> YouTubeMusicPlaylistPage {
        let (firstPage, songs) = try await fetchRows(
            playlistId: playlistId, maxPages: maxPages, throwOnTruncation: throwOnTruncation,
            onPage: { _, songs in await onPage?(songs.compactMap { $0 }) },
            read: { $0["musicResponsiveListItemRenderer"].flatMap(YouTubeMusicItemParser.song) }
        )
        return YouTubeMusicPlaylistParser.page(firstPage: firstPage, songs: songs.compactMap { $0 })
    }

    /// The first page and every page's track rows as dictionaries, for a row parser of your own; `playlistPage` is faster
    /// - Parameter throwOnTruncation: Throws on a repeated token or the page cap instead of returning some of the rows
    /// - Parameter onPage: Called with each page and its rows
    @available(*, deprecated, renamed: "playlistPage")
    public func fetchPlaylistRows(
        playlistId: String,
        maxPages: Int = 100,
        throwOnTruncation: Bool = false,
        onPage: (([String: Any], [[String: Any]]) async -> Void)? = nil
    ) async throws -> (firstPage: [String: Any], rows: [[String: Any]]) {
        let (firstPage, rows) = try await fetchRows(
            playlistId: playlistId, maxPages: maxPages, throwOnTruncation: throwOnTruncation,
            onPage: { page, rows in await onPage?(page.dictionary ?? [:], rows) },
            read: { $0.dictionary ?? [:] }
        )
        return (firstPage.dictionary ?? [:], rows)
    }

    private typealias Rows<Row> = (firstPage: JSONNode, rows: [Row])

    /// Refetches once when the header lists songs but no row has a video id, then throws rather than return an empty playlist
    private func fetchRows<Row>(
        playlistId: String,
        maxPages: Int,
        throwOnTruncation: Bool,
        onPage: ((JSONNode, [Row]) async -> Void)? = nil,
        read: (JSONNode) -> Row
    ) async throws -> Rows<Row> {
        for isRetry in [false, true] {
            var hasTrack = false
            let fetched = try await fetchAllRows(
                playlistId: playlistId, maxPages: maxPages, throwOnTruncation: throwOnTruncation, onPage: onPage
            ) { row in
                hasTrack = hasTrack || Self.videoId(inRow: row) != nil
                return read(row)
            }
            guard !hasTrack, let listed = YouTubeMusicPlaylistParser.headerSongCount(in: fetched.firstPage) else { return fetched }
            guard isRetry else {
                SwiftyTubeLog.notice("fetchPlaylist \(playlistId): header lists \(listed) songs but no row came back, retrying")
                continue
            }
            SwiftyTubeLog.error("fetchPlaylist \(playlistId): still no row for \(listed) listed songs")
            if let dumpPath = Self.dumpDiagnosticJSON(playlistId: playlistId, page: fetched.firstPage) {
                SwiftyTubeLog.error("fetchPlaylist \(playlistId): dumped response JSON to \(dumpPath)")
            }
            throw InnerTubeError.invalidResponseContent("playlist lists \(listed) songs but its page had none")
        }
        throw InnerTubeError.decodingFailed
    }

    /// Every page's rows, following continuations; throws when no page had a playlist shelf
    private func fetchAllRows<Row>(
        playlistId: String,
        maxPages: Int,
        throwOnTruncation: Bool,
        onPage: ((JSONNode, [Row]) async -> Void)?,
        read: (JSONNode) -> Row
    ) async throws -> Rows<Row> {
        var rows: [Row] = []
        var token: String?
        var seenTokens = Set<String>()
        var pages = 0
        var hadShelf = false
        var firstPage: JSONNode?
        repeat {
            // Continuation requests carry only the token; resending browseId
            // makes the server ignore it and return page one again.
            let page: JSONNode
            if let token {
                page = try await client.browseNode(continuation: token)
            } else {
                page = try await client.browseNode(browseId: Self.requestBrowseId(for: playlistId))
            }
            firstPage = firstPage ?? page
            if let items = extractPlaylistItems(from: page) {
                hadShelf = true
                let pageRows = items.map(read)
                rows += pageRows
                await onPage?(page, pageRows)
            }
            token = extractPlaylistContinuation(from: page)
            pages += 1
            if let token, !seenTokens.insert(token).inserted {
                if throwOnTruncation {
                    throw InnerTubeError.truncatedResponse("fetchPlaylist \(playlistId): repeated continuation token")
                }
                SwiftyTubeLog.error("fetchPlaylist \(playlistId): repeated continuation token, stopping")
                break
            }
            if pages >= maxPages {
                if throwOnTruncation {
                    throw InnerTubeError.truncatedResponse("fetchPlaylist \(playlistId): hit \(maxPages)-page cap")
                }
                SwiftyTubeLog.error("fetchPlaylist \(playlistId): hit \(maxPages)-page cap, stopping")
                break
            }
        } while token != nil

        guard hadShelf, let firstPage else {
            throw Self.noShelfError(playlistId: playlistId, page: firstPage ?? .empty)
        }
        return (firstPage, rows)
    }

    /// Logs why a page had no playlist shelf
    private static func noShelfError(playlistId: String, page: JSONNode) -> InnerTubeError {
        let detail = diagnoseNoShelf(in: page)
        SwiftyTubeLog.error("fetchPlaylist \(playlistId): \(detail)")
        if let prompt = signInPromptText(in: page) {
            SwiftyTubeLog.error("fetchPlaylist \(playlistId): server sent a sign-in prompt (\(prompt)) — session not accepted")
            return .sessionExpired
        }
        if let dumpPath = dumpDiagnosticJSON(playlistId: playlistId, page: page) {
            SwiftyTubeLog.error("fetchPlaylist \(playlistId): dumped response JSON to \(dumpPath)")
        }
        return .invalidResponseContent("no playlist shelf in browse response (\(detail))")
    }

    static func dumpDiagnosticJSON(playlistId: String, page: JSONNode) -> String? {
        guard let json = page.dictionary, !json.isEmpty else { return nil }
        do {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            let dir = docs.appendingPathComponent("sync-debug", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let stamp = Int(Date().timeIntervalSince1970) * 1000
            let fileURL = dir.appendingPathComponent("\(playlistId)-\(stamp).json", isDirectory: false)
            let data = try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys, .prettyPrinted])
            try data.prefix(1_048_576).write(to: fileURL, options: .atomic)
            return fileURL.path
        } catch {
            SwiftyTubeLog.debug("fetchPlaylist \(playlistId): diagnostic dump failed: \(error.localizedDescription)")
            return nil
        }
    }

    static func diagnoseNoShelf(in page: JSONNode) -> String {
        func keys(_ node: JSONNode) -> String { node.members.map(\.key).sorted().joined(separator: ",") }
        var parts = ["keys=\(keys(page))"]
        if let contents = page["contents"] { parts.append("contentsKeys=\(keys(contents))") }
        if let message = alertRendererText(in: page) { parts.append("alertText=\(message)") }
        if let message = signInPromptText(in: page) { parts.append("signInMessage=\(message)") }
        if let context = page["responseContext"] {
            parts.append("responseVisitorData=\(context["visitorData"] != nil ? "yes" : "no")")
        }
        return parts.joined(separator: " ")
    }

    static func alertRendererText(in page: JSONNode) -> String? {
        page["alerts"].elements.compactMap { ($0["alertRenderer"] ?? $0["alertWithButtonRenderer"])?["text"]?.text }.first
    }

    static func signInPromptText(in page: JSONNode) -> String? {
        guard page.contains("signInEndpoint") else { return nil }
        var message: String?
        page.forEach(["messageRenderer"]) { renderer, _ in
            message = renderer["text"]?.text ?? renderer["subtext"]?.text
            return message == nil
        }
        return message ?? "sign-in prompt"
    }

    /// Endpoint browse id for a playlist, tolerating ids that already carry
    /// the VL prefix (library rows store the endpoint's id verbatim).
    static func requestBrowseId(for playlistId: String) -> String {
        playlistId.hasPrefix("VL") ? playlistId : "VL\(playlistId)"
    }

    private static func videoId(inRow item: JSONNode) -> String? {
        guard let row = item["musicResponsiveListItemRenderer"] else { return nil }
        let ids = [
            row["videoId"]?.string, row.at("playlistItemData", "videoId")?.string,
            row.at("navigationEndpoint", "watchEndpoint", "videoId")?.string, YouTubeMusicItemParser.playButtonVideoId(of: row)
        ]
        return ids.lazy.compactMap { $0 }.first { !$0.isEmpty }
    }

    /// A page's track rows; nil when it has no list of them
    func extractPlaylistItems(from page: JSONNode) -> [JSONNode]? {
        let shelves = playlistShelves(in: page)
        // Later pages of big or private playlists have rows but no shelf
        let items = shelves.isEmpty ? continuationActionItems(in: page) : shelves.flatMap { Array($0["contents"].elements) }
        if shelves.isEmpty, items.isEmpty { return nil }
        // Page markers aren't tracks
        return items.filter { $0["continuationItemRenderer"] == nil }
    }

    /// The next page's token. The section list's own is the last resort, as it usually leads to the next section, not more tracks
    func extractPlaylistContinuation(from page: JSONNode) -> String? {
        playlistShelves(in: page).lazy.compactMap { $0.nextContinuation ?? self.trailingContinuationToken(in: $0["contents"].elements) }.first
            ?? trailingContinuationToken(in: continuationActionItems(in: page))
            ?? page.at("contents", "twoColumnBrowseResultsRenderer", "secondaryContents", "sectionListRenderer")?.nextContinuation
    }

    /// Every list that can hold tracks: the first tab's, the second column's, then a continuation's
    private func playlistShelves(in page: JSONNode) -> [JSONNode] {
        let sections = (BrowseLens.browseSections(page) ?? []) + BrowseLens.secondarySections(page)
        let next = page["continuationContents"]
        return sections.compactMap { section in
            let content = section.at("itemSectionRenderer", "contents").elements.first ?? section
            return content["musicPlaylistShelfRenderer"] ?? content["musicShelfRenderer"]
        } + [next?["musicPlaylistShelfContinuation"], next?["musicShelfContinuation"]].compactMap { $0 }
    }

    private func continuationActionItems(in page: JSONNode) -> [JSONNode] {
        [page["onResponseReceivedActions"], page["onResponseReceivedEndpoints"]].flatMap { actions in
            actions.elements.flatMap { Array($0.at("appendContinuationItemsAction", "continuationItems").elements) }
        }
    }

    /// The token in a list's page marker, which sometimes sits among other commands
    private func trailingContinuationToken(in items: some Sequence<JSONNode>) -> String? {
        for item in items {
            guard let endpoint = item.at("continuationItemRenderer", "continuationEndpoint") else { continue }
            if let token = endpoint.at("continuationCommand", "token")?.string, !token.isEmpty { return token }
            for command in endpoint.at("commandExecutorCommand", "commands").elements {
                guard let continuation = command["continuationCommand"],
                      continuation["request"]?.string == "CONTINUATION_REQUEST_TYPE_BROWSE",
                      let token = continuation["token"]?.string, !token.isEmpty else { continue }
                return token
            }
        }
        return nil
    }
}
