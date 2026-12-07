//
//  CipherExecutor.swift
//  SwiftyTube
//
//  Created by 686udjie on 03/10/2026.
//

import Foundation

/// Cipher calls on SwiftyJS (player.js in JavaScriptCore, no WebView), plus
/// one-line provider wiring.
public actor CipherExecutor {
    public static let shared = CipherExecutor()

    private let fetcher: PlayerJsFetcher
    private let engine: JSCipherEngine

    public init(fetcher: PlayerJsFetcher = .shared) {
        self.init(fetcher: fetcher, engine: fetcher === PlayerJsFetcher.shared ? .shared : JSCipherEngine(fetcher: fetcher))
    }

    init(fetcher: PlayerJsFetcher, engine: JSCipherEngine) {
        self.fetcher = fetcher
        self.engine = engine
    }

    /// Signs a `signatureCipher` / `cipher` value and rewrites its `n`.
    public func resolveCipherURL(cipherText: String) async throws -> String {
        try await engine.resolveCipherURL(cipherText: cipherText)
    }

    public func getSignatureTimestamp() async throws -> Int {
        try await fetcher.getSignatureTimestamp()
    }

    /// Compiles the current player in the background so the first ciphered
    /// stream does not wait for it. `allowNetwork: false` only uses a fresh
    /// on-disk player; apps can pass `true` at launch.
    public nonisolated func prewarm(allowNetwork: Bool = false, priority: TaskPriority = .utility) {
        engine.prewarm(allowNetwork: allowNetwork, priority: priority)
    }

    /// Compiles the current player now, at the caller's priority.
    /// `StreamResolveProviders.live` runs it when a resolve reaches a client
    /// that signs its streams, with `allowNetwork` set: that client's
    /// `signatureTimestamp` lookup needs the same player anyway, and the two
    /// share one hash check and download.
    public nonisolated func prepare(allowNetwork: Bool = false) async {
        await engine.prepare(allowNetwork: allowNetwork)
    }
}

public extension StreamResolveProviders {
    /// Full cipher wiring for `StreamResolver.resolve`.
    static var live: StreamResolveProviders {
        StreamResolveProviders(
            signatureTimestamp: { try? await PlayerJsFetcher.shared.getSignatureTimestamp() },
            cipherURL: { cipherText, _ in
                try await CipherExecutor.shared.resolveCipherURL(cipherText: cipherText)
            },
            playerJs: { try await PlayerJsFetcher.shared.getPlayerJs() },
            onStreamRejection: { await PlayerConfigStore.shared.notifyStreamRejection() },
            prepare: { await CipherExecutor.shared.prepare(allowNetwork: true) }
        )
    }
}
