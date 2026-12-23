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
    /// Real `params` blobs captured from a `/next` watch response — one per
    /// bell menu option, in All / Personalized / None order.
    private let allParams = "ChhVQ1pYRFhEcThfd3ZwVDl5MDRVYUQ4dEESAggCGAAgBFITCgIIAxILZ3I4RnpDUGNadFkYAA%3D%3D"
    private let personalizedParams = "ChhVQ1pYRFhEcThfd3ZwVDl5MDRVYUQ4dEESAggBGAAgBFITCgIIAxILZ3I4RnpDUGNadFkYAA%3D%3D"
    private let noneParams = "ChhVQ1pYRFhEcThfd3ZwVDl5MDRVYUQ4dEESAggDGAAgBFITCgIIAxILZ3I4RnpDUGNadFkYAA%3D%3D"
    private let channelId = "UCZXDXDq8_wvpT9y04UaD8tA"

    private func fixture(_ params: [String]) -> [String: Any] {
        [
            "contents": [
                "items": params.map { p in
                    [
                        "menuServiceItemRenderer": [
                            "defaultServiceEndpoint": [
                                "modifyChannelNotificationPreferenceEndpoint": [
                                    "params": p
                                ]
                            ]
                        ]
                    ]
                }
            ]
        ]
    }

    @Test("decodes preference index from server params")
    func decodesIndex() {
        #expect(NotificationPreferenceParams.preferenceIndex(inParams: allParams) == 2)
        #expect(NotificationPreferenceParams.preferenceIndex(inParams: personalizedParams) == 1)
        #expect(NotificationPreferenceParams.preferenceIndex(inParams: noneParams) == 3)
        #expect(NotificationPreferenceParams.preferenceIndex(inParams: "!!!") == nil)
    }

    @Test("params too short to hold a preference decode to nothing")
    func shortParams() {
        #expect(NotificationPreferenceParams.preferenceIndex(inParams: "") == nil)
        #expect(NotificationPreferenceParams.preferenceIndex(inParams: "EgI=") == nil)
        #expect(NotificationPreferenceParams.preferenceIndex(inParams: "EgII") == nil)
    }

    @Test("maps proto indices to preferences")
    func protoIndices() {
        #expect(YouTubeNotificationPreference(protoIndex: 1) == .personalized)
        #expect(YouTubeNotificationPreference(protoIndex: 2) == .all)
        #expect(YouTubeNotificationPreference(protoIndex: 3) == YouTubeNotificationPreference.none)
        #expect(YouTubeNotificationPreference(protoIndex: 9) == nil)
    }

    @Test("picks the endpoint matching the requested preference")
    func picksEndpoint() {
        let json = fixture([allParams, personalizedParams, noneParams])
        #expect(
            NotificationPreferenceParams.endpoint(
                for: .all, channelId: channelId, in: .converted(json)
            )?.params == allParams
        )
        #expect(
            NotificationPreferenceParams.endpoint(
                for: .personalized, channelId: channelId, in: .converted(json)
            )?.params == personalizedParams
        )
        #expect(
            NotificationPreferenceParams.endpoint(
                for: .none, channelId: channelId, in: .converted(json)
            )?.params == noneParams
        )
    }

    @Test("rejects params for a different channel")
    func rejectsOtherChannel() {
        let json = fixture([allParams])
        #expect(
            NotificationPreferenceParams.endpoint(
                for: .all, channelId: "UCother", in: .converted(json)
            ) == nil
        )
    }

    /// Bell-menu shape: `menuServiceItemRenderer` items, `isSelected` marks
    /// the current preference, params live under `serviceEndpoint`.
    private func bellFixture(selected selectedParams: String) -> [String: Any] {
        func item(_ p: String, selected: Bool) -> [String: Any] {
            [
                "menuServiceItemRenderer": [
                    "isSelected": selected,
                    "serviceEndpoint": [
                        "modifyChannelNotificationPreferenceEndpoint": ["params": p]
                    ]
                ]
            ]
        }
        return ["contents": ["items": [
            item(allParams, selected: allParams == selectedParams),
            item(personalizedParams, selected: personalizedParams == selectedParams),
            item(noneParams, selected: noneParams == selectedParams)
        ]]]
    }

    @Test("reads the selected preference from the bell menu")
    func readsSelected() {
        #expect(
            NotificationPreferenceParams.selectedPreference(
                channelId: channelId, in: .converted(bellFixture(selected: allParams))
            ) == .all
        )
        #expect(
            NotificationPreferenceParams.selectedPreference(
                channelId: channelId, in: .converted(bellFixture(selected: personalizedParams))
            ) == .personalized
        )
        #expect(
            NotificationPreferenceParams.selectedPreference(
                channelId: channelId, in: .converted(bellFixture(selected: noneParams))
            ) == YouTubeNotificationPreference.none
        )
        #expect(
            NotificationPreferenceParams.selectedPreference(
                channelId: "UCother", in: .converted(bellFixture(selected: noneParams))
            ) == nil
        )
    }
}
