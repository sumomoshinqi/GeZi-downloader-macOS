// GeZi for macOS —— 多网盘下载器 (Multi-cloud downloader for macOS)
// Copyright (C) 2026 Yi Yuan (Original GeZi-downloader for Windows)
// Copyright (C) 2026 sumomoshinqi (macOS native port)
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU Affero General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU Affero General Public License for more details.
//
// You should have received a copy of the GNU Affero General Public License
// along with this program.  If not, see <https://www.gnu.org/licenses/agpl-3.0>.

import Foundation
import GeZiCore

/// Global network proxy preference (default: direct connection, ignoring system proxy).
public enum NetworkProxyOptions {
    private static let lock = NSLock()
    private static var _useSystemProxy: Bool = false

    public static var useSystemProxy: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _useSystemProxy
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _useSystemProxy = newValue
        }
    }

    public static func makeSessionConfiguration(
        timeout: TimeInterval = 30,
        maxConnectionsPerHost: Int = 32,
        acceptCookies: Bool = false
    ) -> URLSessionConfiguration {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = max(60, timeout * 2)
        cfg.httpMaximumConnectionsPerHost = maxConnectionsPerHost
        cfg.httpShouldSetCookies = acceptCookies
        cfg.httpCookieAcceptPolicy = acceptCookies ? .always : .never
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        if !useSystemProxy {
            cfg.connectionProxyDictionary = [:]
        }
        return cfg
    }

    public static func buildURL(base: String, query: [String: String]?, omitEmpty: Bool = false) -> String {
        guard let query, !query.isEmpty else { return base }
        var comps = URLComponents(string: base)
        var items = comps?.queryItems ?? []
        for k in query.keys.sorted() {
            let v = query[k] ?? ""
            if omitEmpty && v.isEmpty { continue }
            items.append(URLQueryItem(name: k, value: v))
        }
        comps?.queryItems = items
        if let built = comps?.string {
            return built
        }
        var sep = base.contains("?") ? "&" : "?"
        var out = base
        for k in query.keys.sorted() {
            let v = query[k] ?? ""
            if omitEmpty && v.isEmpty { continue }
            let ek = k.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? k
            let ev = v.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? v
            out += "\(sep)\(ek)=\(ev)"
            sep = "&"
        }
        return out
    }
}

/// Unified cloud drive provider protocol (mirrors upstream `IPanProvider`).
public protocol PanProvider: AnyObject {
    var kind: PanKind { get }
    var displayName: String { get }
    var capabilities: PanCapabilities { get }
    var isLoggedIn: Bool { get }
    var accountName: String { get }
    var avatarUrl: String { get }
    var lastError: String { get }

    func validate() async -> (ok: Bool, nick: String)
    func getSpace() async -> PanSpaceInfo
    func listShare(shareRef: PanShareRef, parentFid: String) async throws -> [PanFileEntry]
    func probeShare(shareRef: PanShareRef) async -> ShareProbeResult
    func getShareDownloadLinks(shareRef: PanShareRef, files: [PanFileEntry], transferFree: Bool) async throws -> [DownloadLink]
    func getOwnDownloadLinks(files: [PanFileEntry]) async throws -> [DownloadLink]
    func listOwnDir(parentId: String) async throws -> [PanFileEntry]
    func cleanupStored(ids: [String]) async
    func deleteFiles(ids: [String]) async throws
}

/// Helper to read all `Set-Cookie` headers from an `HTTPURLResponse` without domain filtering.
public enum ResponseCookieExtractor {
    public static func extract(from response: HTTPURLResponse, url: URL) -> [(String, String)] {
        var out: [(String, String)] = []
        var stringHeaders: [String: String] = [:]
        for (k, v) in response.allHeaderFields {
            if let ks = k as? String, let vs = v as? String {
                stringHeaders[ks] = vs
            }
        }
        let parsed = HTTPCookie.cookies(withResponseHeaderFields: stringHeaders, for: url)
        for c in parsed {
            out.append((c.name, c.value))
        }
        return out
    }
}
