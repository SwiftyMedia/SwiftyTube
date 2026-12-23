//
//  ChannelUploads.swift
//  SwiftyTube
//
//  Created by 686udjie on 22/12/2026.
//

import Foundation

/// A video from a channel's public feed, with the exact time it went up
public struct YouTubeUpload: Sendable, Hashable, Codable {
    /// Has no length, and doesn't say when it's live
    public var video: YouTubeVideo
    public var publishedAt: Date

    public init(video: YouTubeVideo, publishedAt: Date) {
        self.video = video
        self.publishedAt = publishedAt
    }
}

/// A channel's 15 newest uploads, Shorts and streams included, from the
/// public feed it gives feed readers. It needs no account and is a fraction
/// of a channel page's size, so many channels can be checked at once.
public enum ChannelUploads: Sendable {
    /// Newest first; throws a 404 for a channel that's gone, and for a page that isn't a feed
    public static func latest(channelId: String, session: URLSession = .shared) async throws -> [YouTubeUpload] {
        guard var components = URLComponents(string: "https://www.youtube.com/feeds/videos.xml") else {
            throw InnerTubeError.invalidResponse
        }
        components.queryItems = [URLQueryItem(name: "channel_id", value: channelId)]
        guard let url = components.url else { throw InnerTubeError.invalidResponse }
        var request = URLRequest(url: url)
        // As InnerTube requests have; one slow channel holds up everyone checking many
        request.timeoutInterval = 15
        let (data, http) = try await HttpClient.data(for: request, session: session)
        guard (200 ... 299).contains(http.statusCode) else {
            throw InnerTubeError.httpError(statusCode: http.statusCode, data: data)
        }
        return try parse(data: data)
    }

    static func parse(data: Data, now: Date = Date()) throws -> [YouTubeUpload] {
        let reader = FeedReader(now: now)
        let parser = XMLParser(data: data)
        parser.delegate = reader
        // A consent or sign-in page also answers 200
        guard parser.parse(), reader.isFeed else { throw InnerTubeError.invalidResponse }
        return reader.uploads.sorted { $0.publishedAt > $1.publishedAt }
    }

    /// "3 hours ago", worded as YouTube's own rows are in English
    static func timeAgo(from date: Date, to now: Date) -> String {
        let seconds = max(Int(now.timeIntervalSince(date)), 0)
        let days = seconds / 86400
        let (count, unit): (Int, String) = switch seconds {
        case ..<60: (seconds, "second")
        case ..<3600: (seconds / 60, "minute")
        case ..<86400: (seconds / 3600, "hour")
        default:
            switch days {
            case ..<14: (days, "day")
            case ..<30: (days / 7, "week")
            case ..<365: (days / 30, "month")
            default: (days / 365, "year")
            }
        }
        return "\(count) \(unit)\(count == 1 ? "" : "s") ago"
    }
}

/// Reads the feed's `entry` elements
private final class FeedReader: NSObject, XMLParserDelegate {
    private(set) var uploads: [YouTubeUpload] = []
    private(set) var isFeed = false

    private let now: Date
    private let dates = ISO8601DateFormatter()
    private var isInEntry = false
    private var fields: [String: String] = [:]
    private var text = ""

    init(now: Date) {
        self.now = now
    }

    func parser(
        _: XMLParser, didStartElement element: String, namespaceURI _: String?,
        qualifiedName _: String?, attributes: [String: String]
    ) {
        text = ""
        switch element {
        case "feed":
            isFeed = true
        case "entry":
            isInEntry = true
            fields = [:]
        case "link" where attributes["rel"] == "alternate":
            fields["link"] = attributes["href"]
        case "media:thumbnail":
            fields["thumbnail"] = attributes["url"]
        case "media:statistics":
            fields["views"] = attributes["views"]
        default:
            break
        }
    }

    func parser(_: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_: XMLParser, didEndElement element: String, namespaceURI _: String?, qualifiedName _: String?) {
        guard isInEntry else { return }
        switch element {
        case "yt:videoId", "yt:channelId", "title", "name", "published":
            fields[element] = text.trimmingCharacters(in: .whitespacesAndNewlines)
        case "entry":
            isInEntry = false
            if let upload = upload() { uploads.append(upload) }
        default:
            break
        }
    }

    private func upload() -> YouTubeUpload? {
        guard let videoId = fields["yt:videoId"], !videoId.isEmpty,
              let published = fields["published"].flatMap(dates.date(from:)) else { return nil }
        // None yet on one that hasn't aired
        let views = fields["views"].flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil }
        let english = Locale(identifier: "en_US")
        return YouTubeUpload(
            video: YouTubeVideo(
                videoId: videoId,
                title: fields["title"] ?? "",
                channelTitle: fields["name"],
                channelId: fields["yt:channelId"],
                thumbnailURL: fields["thumbnail"],
                viewCountText: views.map { "\($0.formatted(.number.locale(english))) view\($0 == 1 ? "" : "s")" },
                shortViewCountText: views.map {
                    "\($0.formatted(.number.notation(.compactName).locale(english))) view\($0 == 1 ? "" : "s")"
                },
                publishedTimeText: ChannelUploads.timeAgo(from: published, to: now),
                isShort: fields["link"]?.contains("/shorts/") == true,
                publishedAt: published
            ),
            publishedAt: published
        )
    }
}
