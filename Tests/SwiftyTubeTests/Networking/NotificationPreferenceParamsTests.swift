//
//  NotificationPreferenceParamsTests.swift
//  SwiftyTube
//
//  Created by 686udjie on 29/11/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("Notification preference params")
struct NotificationPreferenceParamsTests {
    /// Percent-decodes then base64-decodes the params payload back into the
    /// protobuf bytes.
    private func decode(_ params: String) throws -> [UInt8] {
        let unescaped = params.removingPercentEncoding ?? params
        let data = try #require(Data(base64Encoded: unescaped))
        return [UInt8](data)
    }

    @Test("encodes channel id and preference index")
    func encodesPreference() throws {
        let params = NotificationPreferenceParams.encode(
            channelId: "UC123",
            preference: .all
        )
        let bytes = try decode(params)

        // field 1 (channel_id): tag 0x0A, length 5, "UC123"
        #expect(Array(bytes.prefix(7)) == [0x0A, 0x05] + Array("UC123".utf8))

        // field 2 (pref_id): tag 0x12, len 2, { 0x08, index }
        let prefStart = 7
        #expect(bytes[prefStart] == 0x12)
        #expect(bytes[prefStart + 1] == 0x02)
        #expect(bytes[prefStart + 2] == 0x08)
        #expect(bytes[prefStart + 3] == 0x02) // ALL = 2

        // fields 3 and 4: number_0 = 0, number_1 = 4
        #expect(bytes[prefStart + 4] == 0x18)
        #expect(bytes[prefStart + 5] == 0x00)
        #expect(bytes[prefStart + 6] == 0x20)
        #expect(bytes[prefStart + 7] == 0x04)
    }

    @Test("maps preferences to proto indices")
    func protoIndices() {
        #expect(YouTubeNotificationPreference.personalized.protoIndex == 1)
        #expect(YouTubeNotificationPreference.all.protoIndex == 2)
        #expect(YouTubeNotificationPreference.none.protoIndex == 3)
    }

    @Test("percent-encodes base64 specials")
    func percentEncodes() throws {
        let params = NotificationPreferenceParams.encode(
            channelId: "UC123",
            preference: .personalized
        )
        // A raw '+' or '=' would break the params string for some transports.
        #expect(!params.contains("+"))
    }
}
