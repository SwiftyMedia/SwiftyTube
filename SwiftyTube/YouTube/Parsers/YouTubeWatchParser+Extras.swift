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
    public static func captionLanguages(in json: [String: Any]) -> [YouTubeCaptionLanguage] {
        guard let list = InnerTubeDecode.dict(at: ["captions", "playerCaptionsTracklistRenderer"], in: json),
              let tracks = list["captionTracks"] as? [[String: Any]],
              tracks.contains(where: { $0["isTranslatable"] as? Bool != false }) else { return [] }
        return (list["translationLanguages"] as? [[String: Any]] ?? []).compactMap { language in
            guard let code = language["languageCode"] as? String, !code.isEmpty else { return nil }
            let name = InnerTubeDecode.string(at: ["languageName", "simpleText"], in: language)
                ?? InnerTubeDecode.runsTextTolerant(language["languageName"])
            return YouTubeCaptionLanguage(code: code, name: name ?? code)
        }
    }

    // MARK: - Most replayed

    static func heatmap(in json: [String: Any]) -> YouTubeHeatmap? {
        let mutations = InnerTubeDecode.array(at: ["frameworkUpdates", "entityBatchUpdate", "mutations"], in: json) ?? []
        for mutation in mutations {
            guard let list = InnerTubeDecode.dict(at: ["payload", "macroMarkersListEntity", "markersList"], in: mutation),
                  list["markerType"] as? String == "MARKER_TYPE_HEATMAP" else { continue }
            let markers = (list["markers"] as? [[String: Any]] ?? []).compactMap { marker -> YouTubeHeatmap.Marker? in
                guard let start = InnerTubeDecode.intFromStringOrInt(marker["startMillis"]),
                      let duration = InnerTubeDecode.intFromStringOrInt(marker["durationMillis"]), duration > 0,
                      let intensity = (marker["intensityScoreNormalized"] as? NSNumber)?.doubleValue else { return nil }
                return YouTubeHeatmap.Marker(
                    startSeconds: Double(start) / 1000,
                    durationSeconds: Double(duration) / 1000,
                    intensity: min(max(intensity, 0), 1)
                )
            }
            guard markers.count > 1 else { return nil }
            let labels = InnerTubeDecode.array(at: ["markersDecoration", "timedMarkerDecorations"], in: list) ?? []
            return YouTubeHeatmap(
                markers: markers.sorted { $0.startSeconds < $1.startSeconds },
                peakSeconds: labels.compactMap {
                    InnerTubeDecode.intFromStringOrInt($0["decorationTimeMillis"]).map { Double($0) / 1000 }
                }
            )
        }
        return nil
    }

    // MARK: - Cards

    /// The description panel holds what each card opens; the player's list holds when each is announced
    static func infoCards(in json: [String: Any]) -> [YouTubeInfoCard] {
        var contents: [[String: Any]] = []
        YouTubeFeedParser.walk(json["engagementPanels"] ?? []) { renderer, key in
            guard key == "videoDescriptionInfocardsSectionRenderer", contents.isEmpty else { return }
            contents = (renderer["infocards"] as? [[String: Any]] ?? []).compactMap {
                InnerTubeDecode.dict(at: ["compactInfocardRenderer", "content"], in: $0)
            }
        }
        let cues = (InnerTubeDecode.array(at: ["cards", "cardCollectionRenderer", "cards"], in: json) ?? [])
            .filter(announcesInfoCard)
        return contents.enumerated().compactMap { index, content in
            guard var card = infoCard(from: content) else { return nil }
            // Both lists are in the creator's order
            if cues.count == contents.count, let cue = cues[index]["cardRenderer"] as? [String: Any],
               let range = (cue["cueRanges"] as? [[String: Any]])?.first,
               let start = InnerTubeDecode.intFromStringOrInt(range["startCardActiveMs"]) {
                card.startSeconds = Double(start) / 1000
                card.teaserSeconds = InnerTubeDecode.intFromStringOrInt(range["teaserDurationMs"]).map { Double($0) / 1000 }
            }
            return card
        }
    }

    /// "View corrections" and other notices share the list, but open panels of their own
    private static func announcesInfoCard(_ cue: [String: Any]) -> Bool {
        guard let command = InnerTubeDecode.dict(
            at: ["cardRenderer", "teaser", "simpleCardTeaserRenderer", "onTapCommand"], in: cue
        ) else { return true }
        let panel = InnerTubeDecode.string(at: ["showEngagementPanelEndpoint", "panelIdentifier"], in: command)
        return panel == "engagement-panel-structured-description"
    }

    private static func infoCard(from content: [String: Any]) -> YouTubeInfoCard? {
        guard let renderer = content.values.lazy.compactMap({ $0 as? [String: Any] }).first,
              let title = InnerTubeDecode.runsTextTolerant(renderer["title"]), !title.isEmpty,
              let endpoint = (renderer["navigationEndpoint"] ?? renderer["endpoint"]) as? [String: Any],
              let target = infoCardTarget(endpoint) else { return nil }
        let details = [
            InnerTubeDecode.runsTextTolerant(renderer["shortBylineText"]) ?? InnerTubeDecode.runsTextTolerant(renderer["subtitle"]),
            InnerTubeDecode.runsTextTolerant(renderer["metadataDetails"])
        ].compactMap { $0 }
        return YouTubeInfoCard(
            target: target,
            title: title,
            subtitle: details.isEmpty ? nil : details.joined(separator: " · "),
            thumbnailURL: InnerTubeDecode.thumbnailURLWithScheme(renderer["thumbnailDetails"])
                ?? InnerTubeDecode.thumbnailURLTolerant(renderer)
        )
    }

    private static func infoCardTarget(_ endpoint: [String: Any]) -> YouTubeCreatorLink? {
        if let watch = endpoint["watchEndpoint"] as? [String: Any] {
            if let playlistId = watch["playlistId"] as? String { return .playlist(id: playlistId) }
            return (watch["videoId"] as? String).map { .video(id: $0) }
        }
        if let browseId = InnerTubeDecode.string(at: ["browseEndpoint", "browseId"], in: endpoint) {
            if browseId.hasPrefix("UC") { return .channel(id: browseId) }
            if browseId.hasPrefix("VL") { return .playlist(id: String(browseId.dropFirst(2))) }
            return nil
        }
        return InnerTubeDecode.string(at: ["urlEndpoint", "url"], in: endpoint).flatMap(webLink).map { .link(url: $0) }
    }

    /// An http link with YouTube's redirect wrapper removed; nil for anything that isn't a web page
    static func webLink(_ string: String) -> String? {
        let link = unwrapRedirect(string)
        guard let scheme = URL(string: link)?.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return nil }
        return link
    }

    // MARK: - Report

    /// The Report item under the video, which works like a comment's
    static func reportParams(in json: [String: Any]) -> String? {
        var params: String?
        YouTubeFeedParser.walk(json["contents"] ?? [:]) { renderer, key in
            guard params == nil, key == "videoPrimaryInfoRenderer" else { return }
            let items = InnerTubeDecode.array(at: ["videoActions", "menuRenderer", "items"], in: renderer) ?? []
            params = CommentsParser.reportToken(in: items)
        }
        return params
    }

    // MARK: - Clips

    /// Reads a clip out of what its link resolves to: the times are only in the watch endpoint's protobuf `params`
    static func clip(inResolved json: [String: Any]) -> YouTubeClip? {
        guard let watch = InnerTubeDecode.dict(at: ["endpoint", "watchEndpoint"], in: json),
              let videoId = watch["videoId"] as? String, !videoId.isEmpty,
              let params = (watch["params"] ?? watch["playerParams"]) as? String,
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
