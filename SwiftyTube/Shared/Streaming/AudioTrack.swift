//
//  AudioTrack.swift
//  SwiftyTube
//
//  Created by 686udjie on 11/12/2026.
//

import Foundation

/// One audio language of a video; a dubbed video lists every language's formats side by side
public struct AudioTrack: Decodable, Sendable, Hashable, Identifiable {
    /// `<language>.<n>`, e.g. `en-US.4`
    public let id: String
    /// YouTube's localized label, e.g. "English (US) original" or "Spanish"
    public let displayName: String?
    /// YouTube's pick for this viewer: the original, or a dub in their language
    public let audioIsDefault: Bool?
    /// Original, dubbed or auto-dubbed, from the format's `xtags`; nil when YouTube doesn't say
    public internal(set) var kind: AudioTrackKind?

    private enum CodingKeys: String, CodingKey {
        case id, displayName, audioIsDefault
    }

    public init(id: String, displayName: String? = nil, audioIsDefault: Bool? = nil, kind: AudioTrackKind? = nil) {
        self.id = id
        self.displayName = displayName
        self.audioIsDefault = audioIsDefault
        self.kind = kind
    }

    /// BCP 47 language code, e.g. `en-US`
    public var languageCode: String {
        String(id.split(separator: ".").first ?? Substring(id))
    }

    /// The video's own audio rather than a dub
    public var isOriginal: Bool {
        if let kind { return kind == .original }
        // `.4` marks the original in the track id; the label says so in English
        return id.hasSuffix(".4") || displayName?.localizedCaseInsensitiveContains("original") == true
    }

    /// `en` matches `en` and `en-US`; `zh-Hans` matches only `zh-Hans`
    public func matches(language code: String) -> Bool {
        let track = languageCode.lowercased()
        let wanted = code.lowercased()
        return track == wanted || track.hasPrefix(wanted + "-")
    }
}

/// What an audio track is, from YouTube's `acont` tag
public enum AudioTrackKind: String, Sendable, Hashable {
    case original
    case dubbed
    /// Machine-translated and machine-voiced
    case autoDubbed = "dubbed-auto"
    /// Audio description for blind and low-vision viewers
    case descriptive
    case secondary
}

/// Which language to play when a video has more than one
public enum AudioTrackPreference: Sendable, Hashable {
    /// The video's own audio, never a dub
    case original
    /// YouTube's pick for the viewer, which may be a dub in their language
    case youtubeDefault
    /// A language code such as `es`; the original when the video lacks it
    case language(String)
    /// One track by its id, such as `es.3`; the original when the video lacks it
    case track(String)
}

public extension Format {
    /// This format's language, with its kind filled in; nil for single-language videos
    var track: AudioTrack? {
        guard var track = audioTrack else { return nil }
        track.kind = tags["acont"].flatMap(AudioTrackKind.init(rawValue:))
        return track
    }

    /// YouTube's tags for this format (`acont`, `lang`, `drc`), from `xtags` or the URL
    var tags: [String: String] {
        if let xtags, let decoded = XTags.decode(xtags), !decoded.isEmpty {
            return decoded
        }
        guard let url = url ?? (signatureCipher ?? cipher).flatMap(XTags.cipherURL),
              let value = URLComponents(string: url)?.queryItems?.first(where: { $0.name == "xtags" })?.value
        else { return [:] }
        return XTags.parse(urlValue: value)
    }
}

public extension PlayerResponse {
    /// Every language this video's audio comes in, original first; empty for single-language videos
    var audioTracks: [AudioTrack] {
        FormatSelector.audioTracks(in: streamingData?.adaptiveFormats ?? [])
    }
}

public extension FormatSelector {
    /// Every language in a raw `/player` response, original first; empty for single-language videos
    static func audioTracks(inPlayer json: [String: Any]) -> [AudioTrack] {
        let raw = (json["streamingData"] as? [String: Any])?["adaptiveFormats"] as? [[String: Any]] ?? []
        let formats = raw.filter { $0["audioTrack"] != nil }.compactMap { format -> Format? in
            guard let data = try? JSONSerialization.data(withJSONObject: format) else { return nil }
            return try? JSONDecoder().decode(Format.self, from: data)
        }
        return audioTracks(in: formats)
    }
}

/// YouTube's per-format tags: base64url protobuf in `/player`, `key=value:key=value` in stream URLs
enum XTags {
    static func parse(urlValue: String) -> [String: String] {
        var tags: [String: String] = [:]
        for pair in urlValue.split(separator: ":") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            if parts.count == 2 {
                tags[String(parts[0])] = String(parts[1])
            }
        }
        return tags
    }

    static func cipherURL(_ cipher: String) -> String? {
        URLComponents(string: "?" + cipher)?.queryItems?.first { $0.name == "url" }?.value
    }

    /// Field 1 repeats `{ 1: key, 2: value }`
    static func decode(_ base64url: String) -> [String: String]? {
        var text = base64url.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while text.count % 4 != 0 { text += "=" }
        guard let data = Data(base64Encoded: text),
              let entries = fields(in: [UInt8](data)) else { return nil }
        var tags: [String: String] = [:]
        for entry in entries where entry.number == 1 {
            guard let pair = fields(in: entry.bytes),
                  let key = pair.first(where: { $0.number == 1 }).flatMap({ String(bytes: $0.bytes, encoding: .utf8) }),
                  let value = pair.first(where: { $0.number == 2 }).flatMap({ String(bytes: $0.bytes, encoding: .utf8) })
            else { continue }
            tags[key] = value
        }
        return tags
    }

    /// Length-delimited fields of one protobuf message; other wire types are skipped
    private static func fields(in bytes: [UInt8]) -> [(number: Int, bytes: [UInt8])]? {
        var fields: [(number: Int, bytes: [UInt8])] = []
        var index = 0
        func varint() -> Int? {
            var value = 0
            var shift = 0
            while index < bytes.count, shift < 63 {
                let byte = bytes[index]
                index += 1
                value |= Int(byte & 0x7F) << shift
                if byte & 0x80 == 0 { return value }
                shift += 7
            }
            return nil
        }
        while index < bytes.count {
            guard let key = varint() else { return nil }
            switch key & 0x7 {
            case 0:
                guard varint() != nil else { return nil }
            case 1:
                index += 8
            case 2:
                guard let length = varint(), length >= 0, index + length <= bytes.count else { return nil }
                fields.append((key >> 3, Array(bytes[index ..< index + length])))
                index += length
            case 5:
                index += 4
            default:
                return nil
            }
        }
        return index == bytes.count ? fields : nil
    }
}
