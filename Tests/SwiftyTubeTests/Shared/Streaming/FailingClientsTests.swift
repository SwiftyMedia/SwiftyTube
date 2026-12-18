//
//  FailingClientsTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation
import os
import Testing

@testable import SwiftyTube

@Suite("Failing clients")
struct FailingClientsTests {
    /// A clock the test moves by hand
    private final class TestClock: Sendable {
        private let instant = OSAllocatedUnfairLock(initialState: ContinuousClock.now)
        var now: ContinuousClock.Instant { instant.withLock { $0 } }
        func advance(by duration: Duration) { instant.withLock { $0 += duration } }
    }

    private let chain = [YouTubeClient.visionOS, .androidVr1_65_10, .webRemix].map {
        FallbackClient(client: $0, skipValidation: false)
    }

    private func names(_ chain: [FallbackClient]) -> [String] { chain.map(\.client.clientName) }

    @Test("Two failures in a row send a client last until it succeeds")
    func repeatedFailures() {
        let clock = TestClock()
        let failing = FailingClients { clock.now }
        failing.failed(.visionOS)
        #expect(failing.ordered(chain) == chain)

        failing.failed(.visionOS)
        #expect(names(failing.ordered(chain)) == ["ANDROID_VR", "WEB_REMIX", "VISIONOS"])

        failing.succeeded(.visionOS)
        #expect(failing.ordered(chain) == chain)
    }

    @Test("Cooldowns end, and old failures are forgotten")
    func expiry() {
        let clock = TestClock()
        let failing = FailingClients { clock.now }
        failing.failed(.visionOS, urlRejected: true)
        #expect(failing.isCoolingDown(.visionOS))
        clock.advance(by: FailingClients.rejectedURLCooldown)
        #expect(!failing.isCoolingDown(.visionOS))

        failing.failed(.webRemix)
        clock.advance(by: FailingClients.memory)
        failing.failed(.webRemix)
        #expect(!failing.isCoolingDown(.webRemix))
    }

    @Test("When every client is failing the order stays as it is")
    func everyClientFailing() {
        let failing = FailingClients()
        for entry in chain { failing.failed(entry.client, urlRejected: true) }
        #expect(failing.ordered(chain) == chain)
    }

    @Test("YouTube's answers about a video don't count against the client")
    func unplayableIsNotAFailure() {
        let failing = FailingClients()
        var progress = ChainProgress(retired: RetiredClients())
        for _ in 0 ..< 3 {
            progress.note(StreamError.unplayable(reason: "Video unavailable"), from: .visionOS, failing: failing)
        }
        #expect(!failing.isCoolingDown(.visionOS))

        progress.note(URLError(.timedOut), from: .visionOS, failing: failing)
        progress.note(URLError(.timedOut), from: .visionOS, failing: failing)
        #expect(failing.isCoolingDown(.visionOS))
    }

    @Test("A cancelled resolve doesn't count against the client")
    func cancellationIsNotAFailure() {
        let failing = FailingClients()
        var progress = ChainProgress(retired: RetiredClients())
        for _ in 0 ..< 3 {
            progress.note(CancellationError(), from: .visionOS, failing: failing)
            progress.note(URLError(.cancelled), from: .visionOS, failing: failing)
        }
        #expect(!failing.isCoolingDown(.visionOS))
    }

    @Test("Only a URL googlevideo refused starts the long cooldown; no answer counts as one failure")
    func urlChecks() {
        let failing = FailingClients()
        failing.failed(.visionOS, after: .opens)
        failing.failed(.visionOS, after: .unreachable)
        #expect(!failing.isCoolingDown(.visionOS))
        failing.failed(.visionOS, after: .unreachable)
        #expect(failing.isCoolingDown(.visionOS))

        failing.failed(.webRemix, after: .refused(status: 403))
        #expect(failing.isCoolingDown(.webRemix))

        // A busy googlevideo is one ordinary failure, not a rejected URL
        failing.failed(.androidVr1_65_10, after: .refused(status: 503))
        #expect(!failing.isCoolingDown(.androidVr1_65_10))
        failing.failed(.androidVr1_65_10, after: .refused(status: 429))
        #expect(failing.isCoolingDown(.androidVr1_65_10))
    }

    @Test("Reordering keeps every client exactly once")
    func orderingKeepsEveryClient() {
        let failing = FailingClients()
        failing.failed(.androidVr1_65_10, urlRejected: true)
        let ordered = failing.ordered(chain)
        #expect(names(ordered) == ["VISIONOS", "WEB_REMIX", "ANDROID_VR"])
        #expect(Set(names(ordered)) == Set(names(chain)) && ordered.count == chain.count)
    }
}
