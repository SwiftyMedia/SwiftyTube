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
        await primeVisitorData()
        let response: PlayerResponse = try await playerResponse(videoId: videoId, client: .androidVr1_65_10)
        return response.storyboard
    }
}
