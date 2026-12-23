//
//  YouTubeWatchParser+Extras.swift
//  SwiftyTube
//
//  Created by 686udjie on 21/12/2026.
//

import Foundation

extension YouTubeWatchParser {
    // MARK: - Caption translation

    /// What YouTube can translate the video's captions into, from a `/player`
    /// response, for `YouTubeCaptionTrack.translated(to:)`; empty without captions
    public static func captionLanguages(in player: JSONNode) -> [YouTubeCaptionLanguage] {
        guard let list = player.at("captions", "playerCaptionsTracklistRenderer"),
              list["captionTracks"].elements.contains(where: { $0["isTranslatable"]?.bool != false }) else { return [] }
        return list["translationLanguages"].elements.compactMap { language in
            guard let code = language["languageCode"]?.string, !code.isEmpty else { return nil }
            return YouTubeCaptionLanguage(code: code, name: language["languageName"]?.text ?? code)
        }
    }

    // MARK: - Most replayed

    static func heatmap(in page: JSONNode) -> YouTubeHeatmap? {
        for mutation in page.at("frameworkUpdates", "entityBatchUpdate", "mutations").elements {
            guard let list = mutation.at("payload", "macroMarkersListEntity", "markersList"),
                  list["markerType"]?.string == "MARKER_TYPE_HEATMAP" else { continue }
            let markers = list["markers"].elements.compactMap { marker -> YouTubeHeatmap.Marker? in
                guard let start = marker["startMillis"]?.intOrText,
                      let duration = marker["durationMillis"]?.intOrText, duration > 0,
                      let intensity = marker["intensityScoreNormalized"]?.double else { return nil }
                return YouTubeHeatmap.Marker(
                    startSeconds: Double(start) / 1000,
                    durationSeconds: Double(duration) / 1000,
                    intensity: min(max(intensity, 0), 1)
                )
            }
            guard markers.count > 1 else { return nil }
            return YouTubeHeatmap(
                markers: markers.sorted { $0.startSeconds < $1.startSeconds },
                peakSeconds: list.at("markersDecoration", "timedMarkerDecorations").elements.compactMap {
                    $0["decorationTimeMillis"]?.intOrText.map { Double($0) / 1000 }
                }
            )
        }
        return nil
    }

    // MARK: - Cards

    /// The description panel holds what each card opens; the player's list holds when each is announced
    static func infoCards(in page: JSONNode) -> [YouTubeInfoCard] {
        var contents: [JSONNode] = []
        page["engagementPanels"]?.forEach(["videoDescriptionInfocardsSectionRenderer"]) { section, _ in
            contents = section["infocards"].elements.compactMap { $0.at("compactInfocardRenderer", "content") }
            return contents.isEmpty
        }
        let cues = page.at("cards", "cardCollectionRenderer", "cards").elements.filter(announcesInfoCard)
        return contents.enumerated().compactMap { index, content in
            guard var card = infoCard(from: content) else { return nil }
            // Both lists are in the creator's order
            if cues.count == contents.count, let range = cues[index].at("cardRenderer", "cueRanges").elements.first,
               let start = range["startCardActiveMs"]?.intOrText {
                card.startSeconds = Double(start) / 1000
                card.teaserSeconds = range["teaserDurationMs"]?.intOrText.map { Double($0) / 1000 }
            }
            return card
        }
    }

    /// "View corrections" and other notices share the list, but open panels of their own
    private static func announcesInfoCard(_ cue: JSONNode) -> Bool {
        guard let command = cue.at("cardRenderer", "teaser", "simpleCardTeaserRenderer", "onTapCommand") else { return true }
        return command.at("showEngagementPanelEndpoint", "panelIdentifier")?.string == "engagement-panel-structured-description"
    }

    private static func infoCard(from content: JSONNode) -> YouTubeInfoCard? {
        guard let row = content.members.first(where: { $0.value.isObject })?.value,
              let title = row["title"]?.text, !title.isEmpty,
              let target = (row["navigationEndpoint"] ?? row["endpoint"]).flatMap(infoCardTarget) else { return nil }
        let details = [row["shortBylineText"]?.text ?? row["subtitle"]?.text, row["metadataDetails"]?.text].compactMap { $0 }
        return YouTubeInfoCard(
            target: target,
            title: title,
            subtitle: details.isEmpty ? nil : details.joined(separator: " · "),
            thumbnailURL: row["thumbnailDetails"]?.thumbnailURLWithScheme ?? row.thumbnailURL
        )
    }

    private static func infoCardTarget(_ endpoint: JSONNode) -> YouTubeCreatorLink? {
        if let watch = endpoint["watchEndpoint"] {
            if let playlistId = watch["playlistId"]?.string { return .playlist(id: playlistId) }
            return watch["videoId"]?.string.map { .video(id: $0) }
        }
        if let browseId = endpoint.at("browseEndpoint", "browseId")?.string {
            if browseId.hasPrefix("UC") { return .channel(id: browseId) }
            if browseId.hasPrefix("VL") { return .playlist(id: String(browseId.dropFirst(2))) }
            return nil
        }
        return endpoint.at("urlEndpoint", "url")?.string.flatMap(webLink).map { .link(url: $0) }
    }

    /// An http link with YouTube's redirect wrapper removed; nil for anything that isn't a web page
    static func webLink(_ string: String) -> String? {
        let link = unwrapRedirect(string)
        guard let scheme = URL(string: link)?.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return nil }
        return link
    }

    // MARK: - Report

    /// The Report item under the video, which works like a comment's
    static func reportParams(in page: JSONNode) -> String? {
        var params: String?
        page["contents"]?.forEach(["videoPrimaryInfoRenderer"]) { info, _ in
            params = CommentsParser.reportToken(in: info.at("videoActions", "menuRenderer", "items"))
            return params == nil
        }
        return params
    }

    // MARK: - Clips

    /// Reads a clip out of what its link resolves to: the times are only in the watch endpoint's protobuf `params`
    static func clip(inResolved json: JSONNode) -> YouTubeClip? {
        guard let watch = json.at("endpoint", "watchEndpoint"),
              let videoId = watch["videoId"]?.string, !videoId.isEmpty,
              let params = (watch["params"] ?? watch["playerParams"])?.string,
              let bytes = SabrBootstrap.decodeBase64URL(params.removingPercentEncoding ?? params, maxBytes: 4096) else { return nil }
        return try? clip(videoId: videoId, params: [UInt8](bytes))
    }

    private static func clip(videoId: String, params: [UInt8]) throws -> YouTubeClip? {
        var reader = try ProtoReader(params)
        while reader.hasRemaining {
            let tag = try reader.tag()
            guard tag.field == 50 else {
                try reader.skip(tag)
                continue
            }
            var clip = try reader.slice()
            var start: Int?
            var end: Int?
            var title: String?
            while clip.hasRemaining {
                let field = try clip.tag()
                switch field.field {
                case 2: start = try clip.int()
                case 3: end = try clip.int()
                case 4: title = try clip.string()
                default: try clip.skip(field)
                }
            }
            guard let start, let end, end > start else { return nil }
            return YouTubeClip(
                videoId: videoId,
                startSeconds: Double(start) / 1000,
                endSeconds: Double(end) / 1000,
                title: title.flatMap { $0.isEmpty ? nil : $0 }
            )
        }
        return nil
    }
}
