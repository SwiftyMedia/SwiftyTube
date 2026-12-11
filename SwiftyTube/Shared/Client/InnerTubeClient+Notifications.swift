//
//  InnerTubeClient+Notifications.swift
//  SwiftyTube
//
//  Created by 686udjie on 29/11/2026.
//

import Foundation

/// Per-channel notification level, matching YouTube's subscription bell.
/// `params` for `notification/modify_channel_preference` are server-issued —
/// see `NotificationPreferenceParams`.
public enum YouTubeNotificationPreference: String, Sendable, Codable, CaseIterable {
    case all
    case personalized
    case none

    /// Index inside the server-issued `Preference` protobuf
    /// (`12 02 08 <index>`).
    var protoIndex: Int {
        switch self {
        case .personalized: return 1
        case .all: return 2
        case .none: return 3
        }
    }

    /// Maps a decoded `Preference.index` back to a preference.
    init?(protoIndex: Int) {
        switch protoIndex {
        case 1: self = .personalized
        case 2: self = .all
        case 3: self = .none
        default: return nil
        }
    }
}

public extension InnerTubeClient {
    /// Sets how often the account is notified about a subscribed channel.
    /// `videoId` must belong to `channelId` — it comes from the watch page
    /// the bell menu is rendered on.
    ///
    /// The endpoint's `params` are minted by the web `/next` response: this
    /// fetches it, finds the `ModifyChannelNotificationPreferenceEndpoint`
    /// for the requested preference, and echoes its params back.
    func setChannelNotificationPreference(
        videoId: String,
        channelId: String,
        preference: YouTubeNotificationPreference,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> [String: Any] {
        // The bell menu only ships on the web watch response.
        let json = try await next(videoId: videoId, client: .web, locale: locale)
        guard let endpoint = NotificationPreferenceParams.endpoint(
            for: preference, channelId: channelId, in: json
        ) else {
            throw InnerTubeError.decodingFailed
        }

        var body: [String: Any] = [
            "context": contextDict(client: client ?? .web, locale: locale),
            "params": endpoint.params
        ]
        if let secondary = endpoint.secondaryParams {
            body["secondaryParams"] = secondary
        }
        return try await post(
            endpoint: "notification/modify_channel_preference",
            body: body,
            client: client ?? .web
        )
    }

    /// Reads the channel's current notification preference from the same
    /// bell menu. Returns nil when the menu isn't in the response (not
    /// subscribed, or a client that doesn't render it).
    func channelNotificationPreference(
        videoId: String,
        channelId: String,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> YouTubeNotificationPreference? {
        // The bell menu only ships on the web watch response.
        let json = try await next(videoId: videoId, client: .web, locale: locale)
        return NotificationPreferenceParams.selectedPreference(
            channelId: channelId, in: json
        )
    }
}

/// Extracts the server-issued `params`/`secondaryParams` for
/// `notification/modify_channel_preference` from a `/next` response.
///
/// YouTube rejects client-built protobufs here — each bell menu item
/// carries a `ModifyChannelNotificationPreferenceEndpoint` node whose
/// `params` embed the channel id, watch video id, and preference index.
enum NotificationPreferenceParams {
    struct Endpoint: Sendable {
        var params: String
        var secondaryParams: String?
    }

    /// The preference marked `isSelected` in the bell menu, decoded from its
    /// params. Nil when nothing is selected or the params don't match.
    static func selectedPreference(
        channelId: String,
        in json: [String: Any]
    ) -> YouTubeNotificationPreference? {
        var found: YouTubeNotificationPreference?
        var stack: [Any] = [json]
        while let node = stack.popLast() {
            if let dict = node as? [String: Any] {
                if let item = dict["menuServiceItemRenderer"] as? [String: Any],
                   item["isSelected"] as? Bool == true,
                   let params = InnerTubeDecode.string(
                       at: ["serviceEndpoint", "modifyChannelNotificationPreferenceEndpoint", "params"],
                       in: item
                   ),
                   paramsReferences(params, channelId: channelId),
                   let index = preferenceIndex(inParams: params),
                   let preference = YouTubeNotificationPreference(protoIndex: index) {
                    found = preference
                    break
                }
                stack.append(contentsOf: dict.values)
            } else if let array = node as? [Any] {
                stack.append(contentsOf: array)
            }
        }
        return found
    }

    /// First endpoint node whose decoded preference index matches
    /// `preference` and whose params reference `channelId`.
    static func endpoint(
        for preference: YouTubeNotificationPreference,
        channelId: String,
        in json: [String: Any]
    ) -> Endpoint? {
        var found: Endpoint?
        var stack: [Any] = [json]
        while let node = stack.popLast() {
            if let dict = node as? [String: Any] {
                if let endpoint = dict["modifyChannelNotificationPreferenceEndpoint"] as? [String: Any],
                   let params = endpoint["params"] as? String,
                   preferenceIndex(inParams: params) == preference.protoIndex,
                   paramsReferences(params, channelId: channelId) {
                    found = Endpoint(
                        params: params,
                        secondaryParams: endpoint["secondaryParams"] as? String
                    )
                    break
                }
                stack.append(contentsOf: dict.values)
            } else if let array = node as? [Any] {
                stack.append(contentsOf: array)
            }
        }
        return found
    }

    /// Decodes `Preference.index` from the params blob. Wire layout:
    /// `… 12 02 08 <index> …` (field 2, length-delimited `Preference`).
    static func preferenceIndex(inParams params: String) -> Int? {
        guard let bytes = decodedBytes(params), bytes.count >= 4 else { return nil }
        for i in 0..<(bytes.count - 3) {
            if bytes[i] == 0x12, bytes[i + 1] == 0x02,
               bytes[i + 2] == 0x08, bytes[i + 3] >= 1, bytes[i + 3] <= 3 {
                return Int(bytes[i + 3])
            }
        }
        return nil
    }

    /// The params embed the channel id as a length-delimited field-1 string.
    private static func paramsReferences(_ params: String, channelId: String) -> Bool {
        let unescaped = params.removingPercentEncoding ?? params
        guard let data = Data(base64Encoded: unescaped) else { return false }
        return data.firstRange(of: Data(channelId.utf8)) != nil
    }

    private static func decodedBytes(_ params: String) -> [UInt8]? {
        let unescaped = params.removingPercentEncoding ?? params
        guard let data = Data(base64Encoded: unescaped) else { return nil }
        return [UInt8](data)
    }
}
