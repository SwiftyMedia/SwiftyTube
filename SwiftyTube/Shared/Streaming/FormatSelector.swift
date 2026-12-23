//
//  FormatSelector.swift
//  SwiftyTube
//
//  Created by 686udjie on 03/10/2026.
//

import Foundation

// Best-format picks. Audio score: quality, channels, codec, bitrate.
// Video prefers H.264 (simulator can't decode VP9).
public enum FormatSelector: Sendable {
    /// Audio-only first, then combined with audio. Nil if none.
    public static func audioBearingFormats(_ formats: [Format]) -> [Format]? {
        var audioFormats = formats.filter { $0.isAudioOnly }
        if audioFormats.isEmpty {
            SwiftyTubeLog.debug("No audio-only formats found - trying combined formats with audio track")
            audioFormats = formats.filter { $0.audioChannels != nil }
        }
        guard !audioFormats.isEmpty else {
            SwiftyTubeLog.debug("No formats with audio track found in \(formats.count) total formats")
            return nil
        }
        return audioFormats
    }

    /// Narrows audio formats to one language, skipping Stable volume copies; falls back to the original
    public static func formats(_ formats: [Format], for preference: AudioTrackPreference) -> [Format] {
        let plain = formats.filter { $0.isDrc != true }
        let pool = plain.isEmpty ? formats : plain
        guard pool.contains(where: { $0.audioTrack != nil }) else { return pool }

        let original = pool.filter { $0.track?.isOriginal == true }
        let preferred: [Format]
        switch preference {
        case .original:
            preferred = original
        case .youtubeDefault:
            preferred = pool.filter { $0.audioTrack?.audioIsDefault == true }
        case .language(let code):
            preferred = pool.filter { $0.audioTrack?.matches(language: code) == true }
        case .track(let id):
            preferred = pool.filter { $0.audioTrack?.id == id }
        }
        let chosen = !preferred.isEmpty ? preferred : !original.isEmpty ? original : pool
        if let track = chosen.first?.audioTrack {
            SwiftyTubeLog.debug("Audio track \(track.id) for \(preference)")
        }
        return chosen
    }

    /// Every language among these formats, original first, then by name
    public static func audioTracks(in formats: [Format]) -> [AudioTrack] {
        var seen = Set<String>()
        let tracks = formats.compactMap(\.track).filter { seen.insert($0.id).inserted }
        return tracks.sorted { a, b in
            if a.isOriginal != b.isOriginal { return a.isOriginal }
            return (a.displayName ?? a.id).localizedStandardCompare(b.displayName ?? b.id) == .orderedAscending
        }
    }

    /// Prefers H.264 (avc/mp4) for compatibility, falling back to the full pool.
    public static func h264PreferredPool(_ formats: [Format], kind: String) -> [Format] {
        let h264 = formats.filter {
            isH264($0) || $0.mimeType?.lowercased().contains("mp4") == true
        }
        if h264.isEmpty {
            SwiftyTubeLog.debug("No H.264 \(kind) format; falling back to any \(kind) format")
        }
        return h264.isEmpty ? formats : h264
    }

    /// Best audio format, optionally restricted to the user's quality tier first.
    public static func bestAudioFormat(
        from formats: [Format],
        preference: AudioQuality = .auto,
        track: AudioTrackPreference = .original
    ) -> Format? {
        guard !formats.isEmpty else {
            SwiftyTubeLog.debug("No formats to select from")
            return nil
        }

        guard let bearing = audioBearingFormats(formats) else { return nil }
        var audioFormats = Self.formats(bearing, for: track)

        if preference != .auto {
            let tier = Self.qualityTier(for: preference)
            let tierFormats = audioFormats.filter { Self.qualityRank($0.audioQuality) == tier }
            if !tierFormats.isEmpty {
                SwiftyTubeLog.debug("Preferring \(preference.rawValue) tier: \(tierFormats.count) format(s)")
                audioFormats = tierFormats
            } else {
                SwiftyTubeLog.debug("No \(preference.rawValue)-tier format, using best available")
            }
        }

        SwiftyTubeLog.debug("Selecting from \(audioFormats.count) audio-bearing formats")

        let selected = audioFormats.max { a, b in
            formatScore(a) < formatScore(b)
        }

        if let selected {
            SwiftyTubeLog.debug(
                "Selected: itag=\(selected.itag ?? 0) quality=\(selected.audioQuality ?? "?")" +
                    " channels=\(selected.audioChannels ?? 0) codec=\(selected.codec)" +
                    " bitrate=\(selected.bitrate ?? 0)"
            )
        } else {
            SwiftyTubeLog.debug("No format could be selected")
        }

        return selected
    }

    /// Maps the user-facing quality preference to the format quality tier.
    private static func qualityTier(for preference: AudioQuality) -> Int {
        switch preference {
        case .high: return 3
        case .medium: return 2
        case .low: return 1
        case .auto: return 0
        }
    }

    /// Maps a format's `AUDIO_QUALITY_*` string to a comparable tier.
    static func qualityRank(_ quality: String?) -> Int {
        switch quality {
        case "AUDIO_QUALITY_HIGH": return 3
        case "AUDIO_QUALITY_MEDIUM": return 2
        case "AUDIO_QUALITY_LOW": return 1
        default: return 0
        }
    }

    /// Best audio for downloads. `.standard` caps near the target, picks smallest.
    public static func bestDownloadFormat(
        from formats: [Format],
        downloadQuality: DownloadQuality = .high,
        standardTargetBitrate: Int = 96_000,
        track: AudioTrackPreference = .original
    ) -> Format? {
        guard !formats.isEmpty else {
            SwiftyTubeLog.debug("No formats to select from (download)")
            return nil
        }

        guard let bearing = audioBearingFormats(formats) else { return nil }
        let audioFormats = Self.formats(bearing, for: track)

        // Prefer formats we can actually fetch (direct URL or cipher).
        let fetchable = audioFormats.filter {
            ($0.url?.isEmpty == false) || $0.signatureCipher != nil || $0.cipher != nil
        }
        let candidates = fetchable.isEmpty ? audioFormats : fetchable

        let aacFormats = candidates.filter { format in
            let codec = format.codec.lowercased()
            return codec.contains("mp4a") || codec.contains("aac")
        }

        var pool = aacFormats.isEmpty ? candidates : aacFormats
        SwiftyTubeLog.debug(
            "Download pool: \(pool.count) format(s)\(aacFormats.isEmpty ? " (no AAC, falling back to Opus)" : " (AAC preferred)")"
        )

        if downloadQuality == .standard {
            let capped = pool.filter { ($0.bitrate ?? standardTargetBitrate) <= standardTargetBitrate + 32_000 }
            if !capped.isEmpty {
                pool = capped
            }
        }

        let selected: Format?
        if downloadQuality == .standard {
            selected = pool.min { ($0.bitrate ?? Int.max) < ($1.bitrate ?? Int.max) }
        } else {
            selected = pool.max { formatScore($0) < formatScore($1) }
        }

        if let selected {
            SwiftyTubeLog.debug(
                "Download selected: itag=\(selected.itag ?? 0) codec=\(selected.codec) bitrate=\(selected.bitrate ?? 0)"
            )
        }

        return selected
    }

    /// Larger than any video YouTube serves
    private static let maxVideoDimension = 100_000

    /// Channel counts outside 0 through this are not real and score as unknown
    private static let maxAudioChannels = 64

    static func formatScore(_ format: Format) -> Int {
        let qualityScore = qualityRank(format.audioQuality) * 10_000
        let channels = format.audioChannels.flatMap { (0 ... maxAudioChannels).contains($0) ? $0 : nil } ?? 2
        let channelsScore = channels * 1_000
        let codecScore = scoreCodec(format.codec) * 100
        let bitrateScore = (format.bitrate ?? 0) / 1000
        return qualityScore + channelsScore + codecScore + bitrateScore
    }

    private static func scoreCodec(_ codec: String) -> Int {
        let lowercased = codec.lowercased()
        if lowercased.contains("opus") { return 2 }
        if lowercased.contains("mp4a") || lowercased.contains("aac") { return 1 }
        return 0
    }

    // MARK: - Video Format Selection

    /// Best muxed (video+audio) format: highest resolution, H.264 first.
    /// `preference` caps the resolution to the nearest height at or below it.
    public static func bestVideoFormat(from formats: [Format], preference: VideoQuality = .auto) -> Format? {
        guard !formats.isEmpty else {
            SwiftyTubeLog.debug("No formats to select from (video)")
            return nil
        }

        let muxedFormats = formats.filter {
            !$0.isAudioOnly
                && $0.width != nil && $0.height != nil
                && $0.audioChannels != nil
                && $0.url != nil
        }

        guard !muxedFormats.isEmpty else {
            SwiftyTubeLog.debug("No muxed (audio+video) formats found in \(formats.count) total formats")
            return nil
        }

        SwiftyTubeLog.debug("Selecting from \(muxedFormats.count) muxed video formats")

        let pool = h264PreferredPool(muxedFormats, kind: "muxed")

        let selected = selectByHeight(pool, preference: preference) { videoFormatScore($0) }

        if let selected {
            SwiftyTubeLog.debug(
                "Selected video: itag=\(selected.itag ?? 0) resolution=\(selected.width ?? 0)x\(selected.height ?? 0) " +
                    "codec=\(selected.codec) bitrate=\(selected.bitrate ?? 0)"
            )
        }

        return selected
    }

    /// Highest-scoring format at or below the preference height; when nothing
    /// fits (only larger streams exist), the smallest one above it.
    static func selectByHeight(
        _ formats: [Format],
        preference: VideoQuality,
        score: (Format) -> Int
    ) -> Format? {
        selectByHeight(formats, preference: preference) { score($0) < score($1) }
    }

    /// `selectByHeight` with an ordering instead of a score. In the fallback
    /// the ordering breaks ties among the smallest streams.
    static func selectByHeight(
        _ formats: [Format],
        preference: VideoQuality,
        by areInIncreasingOrder: (Format, Format) -> Bool
    ) -> Format? {
        guard let target = preference.height else {
            return formats.max(by: areInIncreasingOrder)
        }
        let atOrBelow = formats.filter { ($0.resolution ?? 0) <= target }
        if atOrBelow.isEmpty {
            let smallest = formats.compactMap(\.resolution).min()
            return formats.filter { $0.resolution == smallest }.max(by: areInIncreasingOrder)
        }
        return atOrBelow.max(by: areInIncreasingOrder)
    }

    /// Video-only ranking under a height cap: taller first, then H.264
    /// (avc1), then AV1 (less data than VP9), then higher bitrate.
    static func videoOnlyCappedOrder(_ a: Format, _ b: Format) -> Bool {
        let rank = { (format: Format) in
            switch VideoCodec(codecString: format.codec) {
            case .h264: 2
            case .av1: 1
            case .vp9, nil: 0
            }
        }
        return (a.resolution ?? 0, rank(a), a.bitrate ?? 0) < (b.resolution ?? 0, rank(b), b.bitrate ?? 0)
    }

    /// Where YouTube stops offering H.264
    static let highestH264Resolution = 1080

    /// The pool with every stream above 1080p in a codec the player decodes, HDR left out
    private static func withTallStreams(
        _ pool: [Format],
        from formats: [Format],
        in codecs: Set<VideoCodec>
    ) -> [Format] {
        guard !codecs.isEmpty else { return pool }
        let isTall = { (format: Format) in (format.resolution ?? 0) > highestH264Resolution }
        let tall = formats.filter { format in
            isTall(format) && !format.isHighBitDepth
                && VideoCodec(codecString: format.codec).map { $0 == .h264 || codecs.contains($0) } == true
        }
        let playable = pool.filter { !isTall($0) } + tall
        return playable.isEmpty ? pool : playable
    }

    /// The tallest video-only stream `bestVideoOnlyFormat` would pick with no cap
    static func tallestResolution(in formats: [Format], tallCodecs: Set<VideoCodec>) -> Int? {
        let videoOnly = formats.filter { !$0.isAudioOnly && $0.height != nil && $0.audioChannels == nil && $0.url != nil }
        guard !videoOnly.isEmpty else { return nil }
        let pool = withTallStreams(h264PreferredPool(videoOnly, kind: "video-only"), from: videoOnly, in: tallCodecs)
        return pool.compactMap(\.resolution).max()
    }

    /// avc1/avc3 codec string.
    static func isH264(_ format: Format) -> Bool {
        format.codec.lowercased().contains("avc")
    }

    /// Best DASH video-only format, H.264 preferred for compatibility
    /// (software VP9 stalls low-end devices and the simulator cannot decode
    /// it at all). `.auto` takes the highest resolution. Any other
    /// `preference` caps the height: the tallest stream at or below it, or
    /// the smallest stream when every one is taller. At equal height, avc1
    /// wins (hardware decode everywhere), then the higher bitrate.
    ///
    /// YouTube has no H.264 above 1080p. `tallCodecs` are the others the
    /// player decodes well (in hardware), which are then used above it.
    public static func bestVideoOnlyFormat(
        from formats: [Format],
        preference: VideoQuality = .auto,
        tallCodecs: Set<VideoCodec> = []
    ) -> Format? {
        guard !formats.isEmpty else {
            SwiftyTubeLog.debug("No formats to select from (video-only)")
            return nil
        }

        let videoOnlyFormats = formats.filter {
            !$0.isAudioOnly
                && $0.width != nil && $0.height != nil
                && $0.audioChannels == nil
                && $0.url != nil
        }

        guard !videoOnlyFormats.isEmpty else {
            SwiftyTubeLog.debug("No video-only formats found in \(formats.count) total formats")
            return nil
        }

        SwiftyTubeLog.debug("Selecting from \(videoOnlyFormats.count) video-only formats")

        let pool = withTallStreams(
            h264PreferredPool(videoOnlyFormats, kind: "video-only"),
            from: videoOnlyFormats,
            in: tallCodecs
        )

        let selected: Format?
        if preference.height == nil {
            selected = pool.max { videoFormatScore($0) < videoFormatScore($1) }
        } else {
            selected = selectByHeight(pool, preference: preference, by: videoOnlyCappedOrder)
        }

        if let selected {
            SwiftyTubeLog.debug(
                "Selected video-only (\(preference.rawValue)): itag=\(selected.itag ?? 0)"
                    + " resolution=\(selected.width ?? 0)x\(selected.height ?? 0)"
                    + " codec=\(selected.codec) bitrate=\(selected.bitrate ?? 0)"
            )
        }

        return selected
    }

    private static func videoFormatScore(_ format: Format) -> Int {
        // Sizes past any real video are clamped, so hostile values can't overflow the score
        let widthScore = min(max(format.width ?? 0, 0), maxVideoDimension) * 10
        let heightScore = min(max(format.height ?? 0, 0), maxVideoDimension) * 10
        let bitrateScore = (format.bitrate ?? 0) / 1000
        return widthScore + heightScore + bitrateScore
    }
}
