//
//  YouTubeURLParser.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation

/// What a YouTube or YouTube Music link points at, read on the device without a request
public enum YouTubeLink: Sendable, Hashable {
    case video(id: String)
    case playlist(id: String)
    /// A `MPRE…` browse id or an `OLAK5uy_…` album playlist id
    case album(id: String)
    case artist(channelId: String)

    /// Parses a pasted or shared link; a bare host without a scheme is fine, anything else returns nil
    public init?(_ text: String) {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, !input.contains(where: \.isWhitespace) else { return nil }
        let hasScheme = input.lowercased().hasPrefix("https://") || input.lowercased().hasPrefix("http://")
        guard let components = URLComponents(string: hasScheme ? input : "https://" + input),
              let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
              components.user == nil, components.password == nil,
              let host = components.host?.lowercased()
        else { return nil }
        let path = components.path
        let query = { (name: String) in components.queryItems?.first { $0.name == name }?.value }

        if host == "youtu.be" {
            guard let id = Self.videoId(String(path.dropFirst())) else { return nil }
            self = .video(id: id)
            return
        }
        guard Self.youtubeHosts.contains(host) else { return nil }
        let isMusic = Self.musicHosts.contains(host)

        switch path {
        case "/watch":
            guard let id = query("v").flatMap(Self.videoId) else { return nil }
            self = .video(id: id)
        case "/playlist":
            guard let id = query("list").flatMap(Self.listId) else { return nil }
            self = isMusic && Self.isAlbumId(id) ? .album(id: id) : .playlist(id: id)
        case _ where path.hasPrefix("/shorts/"):
            guard let id = Self.videoId(String(path.dropFirst("/shorts/".count))) else { return nil }
            self = .video(id: id)
        case _ where isMusic && path.hasPrefix("/browse/"):
            guard let id = Self.listId(String(path.dropFirst("/browse/".count))), id.hasPrefix("MPRE") else { return nil }
            self = .album(id: id)
        case _ where isMusic && path.hasPrefix("/channel/"):
            guard let id = Self.listId(String(path.dropFirst("/channel/".count))) else { return nil }
            self = .artist(channelId: id)
        default:
            return nil
        }
    }

    private static let youtubeHosts: Set = ["youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com", "www.music.youtube.com"]
    private static let musicHosts: Set = ["music.youtube.com", "www.music.youtube.com"]
    private static let idCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")

    private static func videoId(_ value: String) -> String? {
        value.count == 11 && listId(value) != nil ? value : nil
    }

    private static func listId(_ value: String) -> String? {
        !value.isEmpty && value.unicodeScalars.allSatisfy(idCharacters.contains) ? value : nil
    }

    private static func isAlbumId(_ id: String) -> Bool {
        id.hasPrefix("OLAK5uy_") || id.hasPrefix("MPRE")
    }
}
