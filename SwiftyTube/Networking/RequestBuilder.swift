//
//  RequestBuilder.swift
//  SwiftyTube
//
//  Created by 686udjie on 03/10/2026.
//

import Foundation

/// URLRequests from config + client + auth. No app singletons.
enum RequestBuilder: Sendable {
    static func buildRequest(
        config: SwiftyTubeConfig,
        endpoint: String,
        body: [String: Any],
        client: YouTubeClient,
        auth: AuthState
    ) -> URLRequest {
        let url = config.service.baseURL.appendingPathComponent(endpoint)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "X-Goog-Api-Format-Version")
        request.setValue("\(client.clientId)", forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(client.clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        request.setValue(config.service.origin, forHTTPHeaderField: "X-Origin")
        request.setValue(config.service.origin + "/", forHTTPHeaderField: "Referer")
        request.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(config.acceptLanguage, forHTTPHeaderField: "Accept-Language")

        if let visitorData = auth.visitorData {
            request.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id")
        }

        if client.loginSupported {
            // YouTube's web client expects the active Google account index on
            // authenticated InnerTube requests. Must match the account the
            // cookies belong to in multi-login profiles, else mutations 401.
            request.setValue("\(auth.authUserIndex ?? 0)", forHTTPHeaderField: "X-Goog-AuthUser")
            request.setValue("true", forHTTPHeaderField: "X-Youtube-Bootstrap-Logged-In")
            if !auth.cookies.isEmpty {
                let cookieString = auth.cookies
                    .map { "\($0.key)=\($0.value)" }
                    .joined(separator: "; ")
                request.setValue(cookieString, forHTTPHeaderField: "Cookie")
            }
            if let authorization = Self.authorizationHeader(auth: auth, origin: config.service.origin) {
                request.setValue(authorization, forHTTPHeaderField: "Authorization")
            }
        }

        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return request
    }

    /// Prefers the modern `_u` triple-hash form when the session carries a
    /// `DATASYNC_ID` user id; falls back to the legacy single hash.
    private static func authorizationHeader(auth: AuthState, origin: String) -> String? {
        if let dataSyncId = auth.dataSyncId,
           let userSessionId = SAPISIDAuth.userSessionId(fromDataSyncId: dataSyncId) {
            return SAPISIDAuth.authorizationHeader(
                sapisid: auth.cookies["SAPISID"],
                sapisid1p: auth.cookies["__Secure-1PAPISID"],
                sapisid3p: auth.cookies["__Secure-3PAPISID"],
                userSessionId: userSessionId,
                origin: origin
            )
        }
        guard let sapisid = auth.sapisid else { return nil }
        return SAPISIDAuth.authorizationHeader(sapisid: sapisid, origin: origin)
    }

    static func buildPlaybackTrackingRequest(
        config: SwiftyTubeConfig,
        trackingUrl: String,
        client: YouTubeClient,
        auth: AuthState,
        playlistId: String? = nil
    ) -> URLRequest? {
        guard var components = URLComponents(string: trackingUrl) else { return nil }

        var queryItems = components.queryItems ?? []
        queryItems.append(URLQueryItem(name: "c", value: client.clientName))
        queryItems.append(URLQueryItem(name: "cpn", value: Self.randomCpn()))
        queryItems.append(URLQueryItem(name: "ver", value: "2"))
        if let playlistId {
            queryItems.append(URLQueryItem(name: "list", value: playlistId))
            queryItems.append(URLQueryItem(
                name: "referrer",
                value: "\(config.service.origin)/playlist?list=\(playlistId)"
            ))
        }
        components.queryItems = queryItems

        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15

        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "X-Goog-Api-Format-Version")
        request.setValue("\(client.clientId)", forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(client.clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        request.setValue(config.service.origin, forHTTPHeaderField: "X-Origin")
        request.setValue(config.service.origin + "/", forHTTPHeaderField: "Referer")
        request.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")

        if let visitorData = auth.visitorData {
            request.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id")
        }

        if client.loginSupported {
            request.setValue("\(auth.authUserIndex ?? 0)", forHTTPHeaderField: "X-Goog-AuthUser")
            if !auth.cookies.isEmpty {
                let cookieString = auth.cookies
                    .map { "\($0.key)=\($0.value)" }
                    .joined(separator: "; ")
                request.setValue(cookieString, forHTTPHeaderField: "Cookie")
            }
            if let sapisid = auth.sapisid {
                request.setValue(
                    SAPISIDAuth.authorizationHeader(sapisid: sapisid, origin: config.service.origin),
                    forHTTPHeaderField: "Authorization"
                )
            }
        }

        return request
    }

    private static let cpnChars = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"

    private static func randomCpn() -> String {
        (0 ..< 16).map { _ in cpnChars.randomElement()! }.map(String.init).joined()
    }
}
