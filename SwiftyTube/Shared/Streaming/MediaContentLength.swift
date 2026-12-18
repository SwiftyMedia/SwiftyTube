//
//  MediaContentLength.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation

public extension InnerTubeClient {
    /// A stream's size in bytes from a HEAD request, without downloading it; nil when the host won't say
    func mediaContentLength(of url: URL) async -> Int64? {
        guard Self.isMediaURL(url) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 15
        // A compressed answer would report the compressed size
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        guard let (_, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse, (200 ... 299).contains(http.statusCode)
        else { return nil }
        let length = http.expectedContentLength
        return length > 0 ? length : nil
    }
}

extension InnerTubeClient {
    /// Only YouTube's media hosts, over https, so the request can't be pointed elsewhere
    static func isMediaURL(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return host == "googlevideo.com" || host.hasSuffix(".googlevideo.com")
    }
}
