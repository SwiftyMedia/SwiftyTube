//
//  YouTubeStoryboard.swift
//  SwiftyTube
//
//  Created by 686udjie on 10/12/2026.
//

import Foundation

/// Seek preview frames: grid sprite sheets at a few sizes, parsed from a `/player` storyboard spec
public struct YouTubeStoryboard: Sendable, Hashable {
    /// In the order YouTube lists them, smallest frames first
    public let levels: [Level]

    /// The biggest frames, for the sharpest preview
    public var largest: Level? {
        levels.max { $0.frameWidth < $1.frameWidth }
    }

    public init(levels: [Level]) {
        self.levels = levels
    }

    /// One frame size and the sheets that hold it
    public struct Level: Sendable, Hashable {
        public let frameWidth: Int
        public let frameHeight: Int
        public let frameCount: Int
        public let columns: Int
        public let rows: Int
        /// Milliseconds between frames; 0 spreads them evenly over the video
        public let intervalMilliseconds: Int
        /// Sheet address with `$M` where a sheet's number goes
        public let sheetURLTemplate: String

        public var framesPerSheet: Int { columns * rows }

        public var sheetCount: Int {
            (frameCount + framesPerSheet - 1) / framesPerSheet
        }

        public func sheetURL(_ index: Int) -> URL? {
            URL(string: sheetURLTemplate.replacingOccurrences(of: "$M", with: String(index)))
        }

        /// The frame for `seconds` into a video `duration` seconds long
        public func frame(at seconds: Double, duration: Double) -> Frame? {
            guard frameCount > 0, framesPerSheet > 0, seconds.isFinite else { return nil }
            let step = intervalMilliseconds > 0
                ? Double(intervalMilliseconds) / 1000
                : duration / Double(frameCount)
            guard step > 0, step.isFinite else { return nil }
            let position = seconds / step
            guard !position.isNaN else { return nil }
            // Clamped as a Double first: Int() traps on infinity or anything past Int's range
            let index = Int(min(max(position, 0), Double(frameCount - 1)))
            let place = index % framesPerSheet
            guard let url = sheetURL(index / framesPerSheet) else { return nil }
            return Frame(
                sheetURL: url,
                x: place % columns * frameWidth,
                y: place / columns * frameHeight,
                width: frameWidth,
                height: frameHeight
            )
        }
    }

    /// Where a frame sits on its sheet, in pixels
    public struct Frame: Sendable, Hashable {
        public let sheetURL: URL
        public let x: Int
        public let y: Int
        public let width: Int
        public let height: Int
    }
}

extension YouTubeStoryboard {
    /// Cap on each spec number: far past any real sheet, low enough that the sheet math can't overflow
    static let maxSpecNumber = 1_000_000

    /// Parses a `playerStoryboardSpecRenderer` spec: a URL with `$L` and `$N`, then one `|`-joined entry per level
    public init?(spec: String) {
        let parts = spec.components(separatedBy: "|")
        guard parts.count > 1, var base = parts.first, !base.isEmpty else { return nil }
        if base.hasPrefix("//") {
            base = "https:" + base
        }
        let separator = base.contains("?") ? "&" : "?"

        var levels: [Level] = []
        // A level's number is its place in the list, even when one before it is skipped
        for (number, part) in parts.dropFirst().enumerated() {
            let fields = part.components(separatedBy: "#")
            guard fields.count == 8 else { continue }
            let sizes = fields[0..<5].compactMap { Int($0) }
            guard sizes.count == 5, sizes.allSatisfy({ $0 > 0 && $0 <= Self.maxSpecNumber }) else { continue }
            let template = base
                .replacingOccurrences(of: "$L", with: String(number))
                .replacingOccurrences(of: "$N", with: fields[6])
                + separator + "sigh=" + fields[7]
            levels.append(Level(
                frameWidth: sizes[0],
                frameHeight: sizes[1],
                frameCount: sizes[2],
                columns: sizes[3],
                rows: sizes[4],
                intervalMilliseconds: max(Int(fields[5]) ?? 0, 0),
                sheetURLTemplate: template
            ))
        }
        guard !levels.isEmpty else { return nil }
        self.init(levels: levels)
    }
}
