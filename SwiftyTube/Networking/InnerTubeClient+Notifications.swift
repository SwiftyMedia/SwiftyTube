//
//  InnerTubeClient+Notifications.swift
//  SwiftyTube
//
//  Created by 686udjie on 29/11/2026.
//

import Foundation

/// Per-channel notification level, matching YouTube's subscription bell
/// options. `protoIndex` is the value inside the `NotificationPreferences`
/// protobuf sent to `notification/modify_channel_preference`.
public enum YouTubeNotificationPreference: String, Sendable, Codable, CaseIterable {
    case all
    case personalized
    case none

    var protoIndex: Int {
        switch self {
        case .personalized: return 1
        case .all: return 2
        case .none: return 3
        }
    }
}

public extension InnerTubeClient {
    /// Sets how often the account is notified about a subscribed channel's
    /// uploads. Only works for channels the account is subscribed to.
    func setChannelNotificationPreference(
        channelId: String,
        preference: YouTubeNotificationPreference,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> [String: Any] {
        let body: [String: Any] = [
            "context": contextDict(client: client, locale: locale),
            "params": NotificationPreferenceParams.encode(
                channelId: channelId,
                preference: preference
            )
        ]
        return try await post(
            endpoint: "notification/modify_channel_preference",
            body: body,
            client: client
        )
    }
}

/// Encodes the `NotificationPreferences` protobuf used by
/// `notification/modify_channel_preference`:
///
/// ```proto
/// message NotificationPreferences {
///   string channel_id = 1;
///   message Preference { int32 index = 1; }
///   Preference pref_id = 2;
///   optional int32 number_0 = 3;  // always 0
///   optional int32 number_1 = 4;  // always 4
/// }
/// ```
enum NotificationPreferenceParams {
    static func encode(channelId: String, preference: YouTubeNotificationPreference) -> String {
        var bytes: [UInt8] = []

        // field 1: channel_id
        appendTag(&bytes, field: 1, wireType: 2)
        appendLengthDelimited(&bytes, Array(channelId.utf8))

        // field 2: pref_id { index }
        var inner: [UInt8] = [0x08] // field 1, varint
        appendVarint(&inner, UInt64(preference.protoIndex))
        appendTag(&bytes, field: 2, wireType: 2)
        appendLengthDelimited(&bytes, inner)

        // field 3: number_0 = 0, field 4: number_1 = 4 (explicit presence)
        bytes.append(contentsOf: [0x18, 0x00])
        bytes.append(contentsOf: [0x20, 0x04])

        return percentEncodedBase64(bytes)
    }

    private static func appendTag(_ bytes: inout [UInt8], field: Int, wireType: Int) {
        appendVarint(&bytes, UInt64(field << 3 | wireType))
    }

    private static func appendLengthDelimited(_ bytes: inout [UInt8], _ payload: [UInt8]) {
        appendVarint(&bytes, UInt64(payload.count))
        bytes.append(contentsOf: payload)
    }

    private static func appendVarint(_ bytes: inout [UInt8], _ value: UInt64) {
        var value = value
        while value >= 0x80 {
            bytes.append(UInt8(value & 0x7F) | 0x80)
            value >>= 7
        }
        bytes.append(UInt8(value))
    }

    /// YouTube.js percent-encodes the base64 params the same way
    /// `encodeURIComponent` does; `+`, `/` and `=` must not survive raw.
    private static func percentEncodedBase64(_ bytes: [UInt8]) -> String {
        let base64 = Data(bytes).base64EncodedString()
        let allowed = CharacterSet(
            charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()"
        )
        return base64.addingPercentEncoding(withAllowedCharacters: allowed) ?? base64
    }
}
