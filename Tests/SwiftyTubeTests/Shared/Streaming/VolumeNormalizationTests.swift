//
//  VolumeNormalizationTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 10/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("Volume normalization")
struct VolumeNormalizationTests {
    @Test("Louder than the target is turned down by the difference")
    func louderIsTurnedDown() {
        #expect(VolumeNormalization.gainDb(forLoudnessDb: 4) == -4)
        // What YouTube's stats show as "Normalized 63% (content loudness 4.0dB)"
        #expect(abs(VolumeNormalization.volume(forLoudnessDb: 4) - 0.631) < 0.001)
    }

    @Test("Quieter than the target, or unknown, plays as it is")
    func quieterOrUnknownIsLeftAlone() {
        #expect(VolumeNormalization.gainDb(forLoudnessDb: -5.2) == 0)
        #expect(VolumeNormalization.gainDb(forLoudnessDb: 0) == 0)
        #expect(VolumeNormalization.gainDb(forLoudnessDb: nil) == 0)
        #expect(VolumeNormalization.gainDb(forLoudnessDb: .nan) == 0)
        #expect(VolumeNormalization.volume(forLoudnessDb: nil) == 1)
    }

    @Test("A format's loudness wins over the video's")
    func formatLoudnessComesFirst() throws {
        let json = """
        {
          "playerConfig": {"audioConfig": {"loudnessDb": 2.5, "perceptualLoudnessDb": -11.5}},
          "streamingData": {"adaptiveFormats": [
            {"itag": 251, "mimeType": "audio/webm; codecs=\\"opus\\"", "loudnessDb": 3.25},
            {"itag": 140, "mimeType": "audio/mp4; codecs=\\"mp4a.40.2\\""}
          ]}
        }
        """
        let response = try JSONDecoder().decode(PlayerResponse.self, from: Data(json.utf8))
        let formats = try #require(response.streamingData?.adaptiveFormats)
        #expect(response.loudnessDb(of: formats[0]) == 3.25)
        #expect(response.loudnessDb(of: formats[1]) == 2.5)
        #expect(response.loudnessDb(of: nil) == 2.5)
    }

    @Test("Without a player config there's no loudness")
    func noPlayerConfig() throws {
        let json = #"{"streamingData": {"formats": [{"itag": 18}]}}"#
        let response = try JSONDecoder().decode(PlayerResponse.self, from: Data(json.utf8))
        #expect(response.playerConfig == nil)
        #expect(response.loudnessDb(of: response.streamingData?.formats?.first) == nil)
    }
}
