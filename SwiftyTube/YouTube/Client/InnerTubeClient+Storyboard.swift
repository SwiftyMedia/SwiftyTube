//
//  InnerTubeClient+Storyboard.swift
//  SwiftyTube
//
//  Created by 686udjie on 10/12/2026.
//

import Foundation

extension InnerTubeClient {
    /// Seek preview frames from Android VR, since guest WEB is unplayable and VISIONOS sends none
    public func storyboard(videoId: String) async throws -> YouTubeStoryboard? {
        try await guestPlayer(videoId: videoId).storyboard
    }

    /// `/player` from Android VR, with the captions and preview frames a guest's WEB is refused
    public func guestPlayer(videoId: String) async throws -> PlayerResponse {
        await primeVisitorData()
        return try await playerResponse(videoId: videoId, client: .androidVr1_65_10)
    }
}
