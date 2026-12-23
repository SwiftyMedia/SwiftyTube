//
//  LiveProbeTests.swift
//  SwiftyTube
//
//  Created by 686udjie on 30/11/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("probe", .enabled(if: LiveYouTubeConfig.isConfigured), .serialized)
@MainActor
struct LiveProbeTests {
    @Test("fresh user session replay")
    func replay() async throws {
        SwiftyTubeLog.handler = { msg, level in print("[LOG:\(level.rawValue)] \(msg)") }
        let (client, _) = try await LiveYouTubeSession.shared.authenticatedClient()
        var auth = await client.currentAuth()

        // fetch watch page for visitorData + DATASYNC_ID (fresh session)
        let vid = "UOpG3ctnI9I"
        let ua = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/158.0.0.0 Safari/537.36"
        let cookieHeader = auth.cookies.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
        var pageReq = URLRequest(url: URL(string: "https://www.youtube.com/watch?v=\(vid)")!)
        pageReq.setValue(ua, forHTTPHeaderField: "User-Agent")
        pageReq.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        let (pageData, _) = try await URLSession.shared.data(for: pageReq)
        let html = String(data: pageData, encoding: .utf8) ?? ""
        for key in ["VISITOR_DATA", "DATASYNC_ID"] {
            if let r = html.range(of: "\"\(key)\":\"") {
                let rest = html[r.upperBound...]
                if let end = rest.firstIndex(of: "\"") {
                    let v = String(rest[..<end])
                    print("\(key) len=\(v.count)")
                    if key == "VISITOR_DATA" { auth.visitorData = v }
                    if key == "DATASYNC_ID" { auth.dataSyncId = v }
                }
            }
        }
        await client.updateAuth(auth)

        // Same session, but on the main YouTube host — the captured working
        // requests went to www.youtube.com, not music.youtube.com.
        let ytClient = InnerTubeClient(config: .youtube, auth: auth)

        let next = try await ytClient.nextNode(videoId: vid, client: .web)
        let watch = YouTubeWatchParser.watch(in: next, videoId: vid)
        let cid = try #require(watch.video?.channelId)
        print("channel=\(cid)")

        // current preference first
        if let cur = try await ytClient.channelNotificationPreference(videoId: vid, channelId: cid, client: .web) {
            print("current=\(cur.rawValue)")
        }

        for pref in [YouTubeNotificationPreference.all, .personalized, .none] {
            do {
                _ = try await ytClient.setChannelNotificationPreference(
                    videoId: vid, channelId: cid, preference: pref, client: .web
                )
                print("\(pref.rawValue): 200")
            } catch InnerTubeError.httpError(let code, let data) {
                let body = String(data: data, encoding: .utf8) ?? "<binary>"
                print("\(pref.rawValue): \(code) \(data.count)b \(body.prefix(400))")
            } catch { print("\(pref.rawValue): ERR \(error)") }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
    }

    @Test("fresh subscribe then set preference")
    func freshSubscribe() async throws {
        SwiftyTubeLog.handler = { msg, level in print("[LOG:\(level.rawValue)] \(msg)") }
        let (client, _) = try await LiveYouTubeSession.shared.authenticatedClient()
        let ytClient = InnerTubeClient(config: .youtube, auth: await client.currentAuth())

        // known-good channel: unsubscribe + resubscribe via API, then retry
        let s = (videoId: "UOpG3ctnI9I", channelId: "UCrhXTeL41OArudcaqa9X2KA")
        print("seed=\(s.videoId) channel=\(s.channelId)")

        // dump subscribeButton endpoint params before subscribing
        var subscribeParams: String?
        if let pre = try? await ytClient.nextNode(videoId: s.videoId, client: .web) {
            var stack: [Any] = [pre.dictionary ?? [:]]
            while let node = stack.popLast() {
                if let dict = node as? [String: Any] {
                    for key in ["subscribeEndpoint", "unsubscribeEndpoint"] {
                        if let ep = dict[key] as? [String: Any] {
                            print("\(key): params=\(ep["params"] ?? "nil") channelIds=\(ep["channelIds"] ?? "nil") keys=\(ep.keys.sorted())")
                            if key == "subscribeEndpoint", subscribeParams == nil {
                                subscribeParams = ep["params"] as? String
                            }
                        }
                    }
                    stack.append(contentsOf: dict.values)
                } else if let array = node as? [Any] {
                    stack.append(contentsOf: array)
                }
            }
        }

        _ = try? await ytClient.unsubscribe(channelId: s.channelId, client: .web)
        try? await Task.sleep(nanoseconds: 2_000_000_000)

        // channel page while unsubscribed → subscribeEndpoint params
        var browseParams: String?
        if let ch = try? await ytClient.browseNode(browseId: s.channelId, client: .web) {
            var stack: [Any] = [ch.dictionary ?? [:]]
            while let node = stack.popLast() {
                if let dict = node as? [String: Any] {
                    if let ep = dict["subscribeEndpoint"] as? [String: Any], browseParams == nil {
                        browseParams = ep["params"] as? String
                        print("unsubscribed browse subscribeEndpoint params=\(ep["params"] ?? "nil") keys=\(ep.keys.sorted())")
                    }
                    stack.append(contentsOf: dict.values)
                } else if let array = node as? [Any] {
                    stack.append(contentsOf: array)
                }
            }
        }
        print("subscribing (auto-harvest params; watch=\(subscribeParams ?? "nil") browse=\(browseParams ?? "nil"))")
        _ = try await ytClient.subscribe(channelId: s.channelId, client: .web)
        // give the subscription time to provision notification settings
        try? await Task.sleep(nanoseconds: 20_000_000_000)

        // dump every modifyChannelNotificationPreferenceEndpoint node
        if let next = try? await ytClient.nextNode(videoId: s.videoId, client: .web) {
            var stack: [Any] = [next.dictionary ?? [:]]
            var i = 0
            while let node = stack.popLast() {
                if let dict = node as? [String: Any] {
                    if let ep = dict["modifyChannelNotificationPreferenceEndpoint"] as? [String: Any] {
                        i += 1
                        let p = ep["params"] as? String ?? ""
                        let sp = ep["secondaryParams"] as? String ?? "-"
                        print("EP\(i) params=\(p.prefix(80))… secondary=\(sp.prefix(40))")
                        print("   decoded=\(String(data: Data(base64Encoded: p.removingPercentEncoding ?? p) ?? Data(), encoding: .utf8) ?? "?")")
                    }
                    stack.append(contentsOf: dict.values)
                } else if let array = node as? [Any] {
                    stack.append(contentsOf: array)
                }
            }
            print("total endpoints=\(i)")
        }

        for pref in [YouTubeNotificationPreference.all, .personalized, .none] {
            do {
                _ = try await ytClient.setChannelNotificationPreference(
                    videoId: s.videoId, channelId: s.channelId, preference: pref, client: .web
                )
                print("\(pref.rawValue): 200")
            } catch InnerTubeError.httpError(let code, let data) {
                let body = String(data: data, encoding: .utf8) ?? "<binary>"
                print("\(pref.rawValue): \(code) \(data.count)b \(body.prefix(300))")
            } catch { print("\(pref.rawValue): ERR \(error)") }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }

        // restore: keep subscribed (it was subscribed before the probe)
        _ = try? await ytClient.subscribe(channelId: s.channelId, client: .web)
    }
}
