//
//  HLSMultivariantPlaylist.swift
//  SwiftyTube
//
//  Created by 686udjie on 04/12/2026.
//

import Foundation

/// One `#EXT-X-STREAM-INF` entry of an HLS multivariant playlist.
public struct HLSVariant: Sendable, Hashable {
    public var bandwidth: Int
    public var width: Int?
    public var height: Int?
    public var uri: String

    public init(bandwidth: Int, width: Int? = nil, height: Int? = nil, uri: String) {
        self.bandwidth = bandwidth
        self.width = width
        self.height = height
        self.uri = uri
    }
}

/// Reads YouTube's live HLS multivariant playlists. The video variants reference
/// separate audio renditions, so players should load the multivariant playlist
/// and only use a variant to pick a bitrate.
public enum HLSMultivariantPlaylist {
    /// Variants in playlist order.
    public static func variants(in playlist: String) -> [HLSVariant] {
        var variants: [HLSVariant] = []
        var pending: [String: String]?
        for rawLine in playlist.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#EXT-X-STREAM-INF:") {
                pending = attributes(line.dropFirst("#EXT-X-STREAM-INF:".count))
            } else if let attrs = pending, !line.isEmpty, !line.hasPrefix("#") {
                pending = nil
                guard let bandwidth = attrs["BANDWIDTH"].flatMap(Int.init) else { continue }
                let size = attrs["RESOLUTION"]?.split(separator: "x").compactMap { Int($0) }
                variants.append(HLSVariant(
                    bandwidth: bandwidth,
                    width: size?.count == 2 ? size?[0] : nil,
                    height: size?.count == 2 ? size?[1] : nil,
                    uri: line
                ))
            }
        }
        return variants
    }

    /// The best variant at or below the quality's height; the smallest one
    /// when none fit; the highest bandwidth for `.auto`.
    public static func variant(for quality: VideoQuality, in variants: [HLSVariant]) -> HLSVariant? {
        guard let maxHeight = quality.height else {
            return variants.max { $0.bandwidth < $1.bandwidth }
        }
        let fitting = variants.filter { ($0.height ?? 0) <= maxHeight }
        if let best = fitting.max(by: { ($0.height ?? 0, $0.bandwidth) < ($1.height ?? 0, $1.bandwidth) }) {
            return best
        }
        return variants.min { ($0.height ?? 0, $0.bandwidth) < ($1.height ?? 0, $1.bandwidth) }
    }

    /// Downloads a playlist. Throws on non-2xx, so a fetch doubles as a
    /// check that the manifest URL is usable.
    public static func fetch(url: String, session: URLSession = .shared) async throws -> String {
        guard let url = URL(string: url) else { throw StreamError.noStreamUrl }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        let (data, response) = try await HttpClient.data(for: request, session: session)
        guard (200 ... 299).contains(response.statusCode) else {
            throw StreamError.validationFailed("HLS manifest HTTP \(response.statusCode)")
        }
        guard let text = String(bytes: data, encoding: .utf8) else {
            throw StreamError.validationFailed("HLS manifest isn't UTF-8")
        }
        return text
    }

    /// `KEY=value,KEY="quoted,value"` attribute lists.
    static func attributes(_ list: Substring) -> [String: String] {
        var result: [String: String] = [:]
        var key = ""
        var value = ""
        var readingValue = false
        var inQuotes = false

        func commit() {
            if !key.isEmpty { result[key] = value }
            key = ""
            value = ""
            readingValue = false
        }

        for char in list {
            switch char {
            case "\"":
                inQuotes.toggle()
            case "," where !inQuotes:
                commit()
            case "=" where !readingValue:
                readingValue = true
            default:
                if readingValue { value.append(char) } else { key.append(char) }
            }
        }
        commit()
        return result
    }
}
