//
//  JSCipherEngine.swift
//  SwiftyTube
//
//  Created by 686udjie on 06/12/2026.
//

import Foundation
import SwiftyJS

/// Signature and n-transform via SwiftyJS: player.js runs in JavaScriptCore
/// on a background queue, with no WebView and no main-thread hops.
///
/// Registry hints are used when known; otherwise SwiftyJS derives them from
/// the player source itself, so a fresh player rotation does not wait for a
/// registry refresh. Compiled players are shared through `PlayerProgramStore`.
public final class JSCipherEngine: Sendable {
    public static let shared = JSCipherEngine()

    private let fetcher: PlayerJsFetcher
    private let configStore: PlayerConfigStore
    private let store: PlayerProgramStore

    public init(
        fetcher: PlayerJsFetcher = .shared,
        configStore: PlayerConfigStore = .shared,
        store: PlayerProgramStore = .shared
    ) {
        self.fetcher = fetcher
        self.configStore = configStore
        self.store = store
    }

    /// The compiled current player, downloading player.js if needed.
    public func program() async throws -> PlayerProgram {
        let player = try await fetcher.getPlayer()
        return try await program(hash: player.hash, js: player.js)
    }

    public func resolveCipherURL(cipherText: String) async throws -> String {
        try await program().signedURL(fromCipher: cipherText, onNFailure: .strip)
    }

    /// Compiles the current player if it is not compiled yet, at the caller's
    /// priority. Without `allowNetwork` it only uses a fresh on-disk player,
    /// so it is free to call on every resolve; errors are logged, not thrown.
    public func prepare(allowNetwork: Bool = false) async {
        do {
            let player: (hash: String, js: String)
            if let cached = await fetcher.cachedPlayer() {
                player = cached
            } else if allowNetwork {
                player = try await fetcher.getPlayer()
            } else {
                return
            }
            _ = try await program(hash: player.hash, js: player.js)
        } catch {
            SwiftyTubeLog.debug("SwiftyJS prewarm skipped: \(error.localizedDescription)")
        }
    }

    /// `prepare` in a background task, so apps can warm up at launch without
    /// competing with playback for the CPU.
    public func prewarm(allowNetwork: Bool = false, priority: TaskPriority = .utility) {
        Task(priority: priority) { [self] in
            await prepare(allowNetwork: allowNetwork)
        }
    }

    /// Keyed by hash alone: when the registry learns new hints for a player
    /// that is already compiled, SwiftyJS re-checks them in the loaded player
    /// instead of compiling it again.
    private func program(hash: String, js: String) async throws -> PlayerProgram {
        let hints = await configStore.config(for: hash).map { PlayerHints(sig: $0.sig, nClass: $0.nClass, sts: $0.sts) }
        return try await store.program(hash: hash, hints: hints) { js }
    }
}
