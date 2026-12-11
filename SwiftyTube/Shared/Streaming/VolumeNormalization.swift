//
//  VolumeNormalization.swift
//  SwiftyTube
//
//  Created by 686udjie on 10/12/2026.
//

import Foundation

/// YouTube's loudness normalization: louder streams are turned down by the difference, quieter play as is
public enum VolumeNormalization {
    /// The gain to play a stream at, in dB; never above zero
    public static func gainDb(forLoudnessDb loudnessDb: Double?) -> Double {
        guard let loudnessDb, loudnessDb.isFinite else { return 0 }
        return min(0, -loudnessDb)
    }

    /// The same gain as a volume factor, for players that take one
    public static func volume(forLoudnessDb loudnessDb: Double?) -> Double {
        pow(10, gainDb(forLoudnessDb: loudnessDb) / 20)
    }
}
