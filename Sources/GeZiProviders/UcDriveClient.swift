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

/// UC Drive endpoints and client fingerprint constants.
public enum UcConstants {
    public static let apiBase = "https://pc-api.uc.cn"
    public static let webBase = "https://drive.uc.cn"
    public static let referer = "https://drive.uc.cn/"
    public static let origin = "https://drive.uc.cn"
    public static let pr = "UCBrowser"
    public static let accountInfoUrl = "https://drive.uc.cn/account/info"
    public static let configUrl = "https://pc-api.uc.cn/1/clouddrive/config?pr=UCBrowser&fr=pc"
    public static let loginUrl = "https://drive.uc.cn/"
    public static let cookiePus = "__pus"
    public static let cookiePuus = "__puus"
    public static let csrfCookieName = "ctoken"
    public static let csrfTokenHeader = "x-csrf-token"
    public static let pageSize = 50

    public static let webUa =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 " +
        "(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
}

/// UC Cloud Drive provider (`pc-api.uc.cn`, `pr=UCBrowser`, `POST /1/clouddrive/share/sharepage/v2/detail`).
public final class UcDriveClient: PanProvider {
    private let apiBase: String
    private let accountInfoUrl: String
    private let session: URLSession
    private let stateLock = NSLock()
    private var cookies: [String: String]
    private var _accountName: String = ""
    private var _avatarUrl: String = ""
    private var _lastError: String = ""
    private var csrfToken: String = ""

    public init(cookie: String = "", apiBase: String? = nil, accountInfoUrl: String? = nil) {
        self.apiBase = (apiBase?.trimmingCharacters(in: CharacterSet(charactersIn: "/"))) ?? UcConstants.apiBase
        self.accountInfoUrl = accountInfoUrl ?? UcConstants.accountInfoUrl
        self.cookies = CookieText.parse(CookieText.normalize(cookie))
        let cfg = NetworkProxyOptions.makeSessionConfiguration(timeout: 30, maxConnectionsPerHost: 32, acceptCookies: false)
        self.session = URLSession(configuration: cfg)
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    public var kind: PanKind { .uc }
    public var displayName: String { "UC网盘" }

    public var capabilities: PanCapabilities {
        PanCapabilities(
            transferFree: true,
            needsCaptcha: false,
            needsSignature: false,
            supportsPasscode: true,
            supportsSubFolder: true,
            requiresLogin: true,
            note: "与夸克同一套后端；支持免转存与转存下载（需要完整 __pus + __puus Cookie）。"
        )
    }

    public var cookieString: String {
        stateLock.lock()
        defer { stateLock.unlock() }
        return CookieText.join(cookies)
    }

    public var isLoggedIn: Bool { !cookieString.isEmpty }

    public var accountName: String {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _accountName
    }

    public var avatarUrl: String {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _avatarUrl
    }

    public var lastError: String {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _lastError
    }

    /// Cheap local pre-check: requires both non-empty `__pus` and `__puus`.
    public static func looksLikeCompleteUcCookie(_ cookie: String) -> Bool {
        guard !cookie.isEmpty else { return false }
        let pus = CookieText.value(named: UcConstants.cookiePus, in: cookie) ?? ""
        let puus = CookieText.value(named: UcConstants.cookiePuus, in: cookie) ?? ""
        return !pus.isEmpty && !puus.isEmpty
    }

    // MARK: - Validation

    public func validateCookie(_ cookie: String) async -> (ok: Bool, nick: String, error: String) {
        let trimmed = cookie.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return (false, "", "Cookie 为空。")
        }
        guard Self.looksLikeCompleteUcCookie(trimmed) else {
            return (false, "", "Cookie 不完整：需要同时包含非空的 __pus 与 __puus。")
        }

        var nick = ""
        var avatar = ""
        if let info = await tryFetchAccountInfo(cookie: trimmed) {
            nick = info.nick
            avatar = info.avatar
        }
        if nick.isEmpty { nick = "UC网盘用户" }

        stateLock.withLock {
            _accountName = nick
            _avatarUrl = avatar
            _lastError = ""
        }
        return (true, nick, "")
    }

    public func validate() async -> (ok: Bool, nick: String) {
        let res = await validateCookie(cookieString)
        stateLock.withLock {
            _lastError = res.ok ? "" : res.error
        }
        return (res.ok, res.nick)
    }

    private func tryFetchAccountInfo(cookie: String) async -> (nick: String, avatar: String)? {
        guard let url = URL(string: accountInfoUrl) else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.httpMethod = "GET"
        req.setValue(UcConstants.webUa, forHTTPHeaderField: "User-Agent")
        req.setValue(UcConstants.referer, forHTTPHeaderField: "Referer")
        req.setValue(UcConstants.origin, forHTTPHeaderField: "Origin")
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue(cookie, forHTTPHeaderField: "Cookie")
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
            let text = String(data: data, encoding: .utf8) ?? ""
            if PanJson.looksLikeHtml(text) { return nil }
            let root = PanJson.deserialize(text)
            guard let d = PanJson.asDict(PanJson.get(root, "data")), !d.isEmpty else { return nil }
            let nick = PanJson.asString(d["nickname"]) ?? PanJson.asString(d["nick_name"]) ?? PanJson.asString(d["name"]) ?? ""
            let avatar = PanJson.asString(d["avatarUri"]) ?? PanJson.asString(d["avatar_uri"]) ?? PanJson.asString(d["avatar"]) ?? ""
            return (nick, avatar)
        } catch {
            return nil
        }
    }

    // MARK: - Share API

    public func getStoken(shareId: String, passcode: String) async throws -> String {
        let res = try await request(
            method: "POST",
            url: apiBase + "/1/clouddrive/share/sharepage/token",
            query: ["pr": UcConstants.pr, "fr": "pc"],
            body: ["pwd_id": shareId, "passcode": passcode]
        )
        _ = try check(res, what: "获取分享凭证")
        return PanJson.asString(PanJson.getPath(res, "data", "stoken")) ?? ""
    }

    public func listShare(shareRef: PanShareRef, parentFid: String) async throws -> [PanFileEntry] {
        let stoken = try await getStoken(shareId: shareRef.shareId, passcode: shareRef.passcode)
        guard !stoken.isEmpty else {
            throw PanApiError("分享链接无效或提取码错误（未取到分享凭证）。")
        }
        let pdir = parentFid.isEmpty ? "0" : parentFid
        var merged: [PanFileEntry] = []

        for page in 1...200 {
            let query: [String: String] = [
                "pr": UcConstants.pr, "fr": "pc",
                "pwd_id": shareRef.shareId, "stoken": stoken, "pdir_fid": pdir,
                "force": "0", "_page": "\(page)", "_size": "\(UcConstants.pageSize)",
                "_fetch_banner": "0", "_fetch_share": "0", "_fetch_total": "1",
                "_sort": "file_type:asc,updated_at:desc",
                "ver": "2", "fetch_share_full_path": "0",
            ]
            let body: [String: Any] = [
                "pwd_id": shareRef.shareId,
                "stoken": stoken,
                "pdir_fid": pdir,
                "force": "0",
                "_page": page,
                "_size": UcConstants.pageSize,
                "_fetch_banner": "0",
                "_fetch_share": "0",
                "_fetch_total": "1",
                "_sort": "file_type:asc,updated_at:desc",
                "ver": "2",
                "fetch_share_full_path": "0",
            ]
            let res = try await request(
                method: "POST",
                url: apiBase + "/1/clouddrive/share/sharepage/v2/detail",
                query: query,
                body: body
            )
            _ = try check(res, what: "读取分享列表")
            let list = PanJson.asArray(PanJson.getPath(res, "data", "list")) ?? []
            for it in list {
                merged.append(normalizeEntry(it, share: true))
            }
            let total = PanJson.asInt64(PanJson.getPath(res, "metadata", "_total"))
            if list.isEmpty || (total > 0 && Int64(merged.count) >= total) {
                break
            }
        }
        return merged
    }

    public func probeShare(shareRef: PanShareRef) async -> ShareProbeResult {
        guard !shareRef.shareId.isEmpty else {
            return ShareProbeResult(status: .unknown, reason: "分享 ID 为空")
        }
        do {
            let stoken = try await getStoken(shareId: shareRef.shareId, passcode: shareRef.passcode)
            if stoken.isEmpty {
                return ShareProbeResult(status: .invalid, reason: "链接已失效，或提取码不对")
            }
            return ShareProbeResult(status: .alive)
        } catch let err as PanApiError {
            let msg = err.message
            if msg.contains("提取码") || msg.contains("密码") || msg.lowercased().contains("passcode") {
                return ShareProbeResult(status: .invalid, reason: "提取码不对")
            }
            if msg.contains("失效") || msg.contains("不存在") || msg.lowercased().contains("invalid") || err.code != nil {
                return ShareProbeResult(status: .invalid, reason: "链接已失效")
            }
            return ShareProbeResult(status: .unknown, reason: "网络没通，暂时判断不了")
        } catch {
            return ShareProbeResult(status: .unknown, reason: "网络没通，暂时判断不了")
        }
    }

    public func getShareDownloadLinks(
        shareRef: PanShareRef,
        files: [PanFileEntry],
        transferFree: Bool
    ) async throws -> [DownloadLink] {
        guard !files.isEmpty else { return [] }
        if !transferFree {
            let delegate = QuarkClient(cookie: cookieString, kind: .uc, apiBase: apiBase)
            return try await delegate.getShareDownloadLinks(shareRef: shareRef, files: files, transferFree: false)
        }

        let stoken = try await getStoken(shareId: shareRef.shareId, passcode: shareRef.passcode)
        guard !stoken.isEmpty else {
            throw PanApiError("分享链接无效或提取码错误（未取到分享凭证）。")
        }

        let profile = PanClientProfile.for(.uc)
        let attempts: [[String: String]] = [
            profile.queryDictionary(extra: [("entry", "ft")]),
            profile.queryDictionary(extra: [("uc_param_str", "")]),
            profile.queryDictionary(extra: [("uc_param_str", ""), ("fr", "android")]),
        ]
        let body: [String: Any] = [
            "fids": files.map(\.fid),
            "fids_token": files.map(\.token),
            "pwd_id": shareRef.shareId,
            "stoken": stoken,
        ]

        var best: [DownloadLink]?
        var lastErr: String?
        for q in attempts {
            do {
                let res = try await request(
                    method: "POST",
                    url: apiBase + "/1/clouddrive/file/download",
                    query: q,
                    body: body
                )
                _ = try check(res, what: "获取分享直链")
                let parsed = parseDownloadData(PanJson.get(res, "data"))
                if parsed.contains(where: { $0.downloadUrl.count > 20 }) {
                    if best == nil || totalScore(parsed) > totalScore(best!) {
                        best = parsed
                    }
                }
            } catch {
                lastErr = error.localizedDescription
            }
        }
        if let best { return best }
        throw PanApiError(lastErr ?? "获取 UC 分享直链失败。")
    }

    public func getOwnDownloadLinks(files: [PanFileEntry]) async throws -> [DownloadLink] {
        guard !files.isEmpty else { return [] }
        let profile = PanClientProfile.for(.uc)
        let res = try await request(
            method: "POST",
            url: apiBase + "/1/clouddrive/file/download",
            query: profile.queryDictionary(extra: [("uc_param_str", "")]),
            body: ["fids": files.map(\.fid)]
        )
        _ = try check(res, what: "获取直链")
        return parseDownloadData(PanJson.get(res, "data"))
    }

    public func listOwnDir(parentId: String) async throws -> [PanFileEntry] {
        let delegate = QuarkClient(cookie: cookieString, kind: .uc, apiBase: apiBase)
        return try await delegate.listOwnDir(parentId: parentId)
    }

    public func getSpace() async -> PanSpaceInfo {
        let delegate = QuarkClient(cookie: cookieString, kind: .uc, apiBase: apiBase)
        return await delegate.getSpace()
    }

    public func cleanupStored(ids: [String]) async {
        let delegate = QuarkClient(cookie: cookieString, kind: .uc, apiBase: apiBase)
        await delegate.cleanupStored(ids: ids)
    }

    public func deleteFiles(ids: [String]) async throws {
        let delegate = QuarkClient(cookie: cookieString, kind: .uc, apiBase: apiBase)
        try await delegate.deleteFiles(ids: ids)
    }

    // MARK: - HTTP Core

    private func ensureCsrf() -> String {
        stateLock.lock()
        defer { stateLock.unlock() }
        if !csrfToken.isEmpty { return csrfToken }
        let ck = CookieText.join(cookies)
        let found = CookieText.value(named: UcConstants.csrfCookieName, in: ck)
            ?? CookieText.value(named: "csrf", in: ck) ?? ""
        csrfToken = found
        return found
    }

    private func request(
        method: String,
        url: String,
        query: [String: String]? = nil,
        body: Any? = nil
    ) async throws -> Any? {
        let fullStr = NetworkProxyOptions.buildURL(base: url, query: query)
        guard let fullUrl = URL(string: fullStr) else {
            throw PanApiError("无效 URL")
        }

        let profile = PanClientProfile.for(.uc)
        var req = URLRequest(url: fullUrl, timeoutInterval: 30)
        req.httpMethod = method
        var hdrs: [String: String] = [
            "User-Agent": profile.apiUserAgent,
            "Referer": profile.referer,
            "Origin": profile.origin,
        ]
        profile.applyHeaders(to: &hdrs)
        let csrf = ensureCsrf()
        if !csrf.isEmpty {
            hdrs[UcConstants.csrfTokenHeader] = csrf
        }
        let ck = cookieString
        if !ck.isEmpty {
            hdrs["Cookie"] = ck
        }
        for (k, v) in hdrs { req.setValue(v, forHTTPHeaderField: k) }

        if let body {
            req.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
            req.httpBody = PanJson.serializeData(body)
        }

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw PanApiError("无效 HTTP 响应")
        }

        // Merge non-empty Set-Cookies
        let extracted = ResponseCookieExtractor.extract(from: http, url: fullUrl)
        stateLock.withLock {
            for (k, v) in extracted where !k.isEmpty && !v.isEmpty {
                cookies[k] = v
                if k.lowercased() == UcConstants.csrfCookieName { csrfToken = v }
            }
        }

        let text = String(data: data, encoding: .utf8) ?? ""
        if !(200..<300).contains(http.statusCode) {
            throw PanApiError("UC 接口返回 HTTP \(http.statusCode)：\(PanJson.truncate(text, max: 200))", httpStatus: http.statusCode)
        }
        guard let obj = PanJson.deserialize(text) else {
            if PanJson.looksLikeHtml(text) {
                throw PanApiError("UC 网盘登录态无效或已过期（服务端返回了登录页而非数据）。请重新登录后更新 Cookie。")
            }
            throw PanApiError("UC 接口返回了无法解析的内容：\(PanJson.truncate(text, max: 200))")
        }
        return obj
    }

    private func check(_ res: Any?, what: String) throws -> Any {
        guard let d = PanJson.asDict(res) else {
            throw PanApiError("\(what)失败：返回内容不是对象。")
        }
        var code = PanJson.asInt(d["code"])
        if code == 0 {
            code = PanJson.asInt(d["status"])
        }
        if code == 0 || code == 200 {
            return d
        }
        let msg = PanJson.asString(d["message"]) ?? PanJson.asString(d["msg"]) ?? ""
        throw PanApiError("\(what)失败（code=\(code)）：\(msg)", code: "\(code)")
    }

    private func normalizeEntry(_ it: Any, share: Bool) -> PanFileEntry {
        PanFileEntry(
            fid: PanJson.asString(PanJson.get(it, "fid")) ?? PanJson.asString(PanJson.get(it, "file_id")) ?? "",
            name: PanJson.asString(PanJson.get(it, "file_name")) ?? PanJson.asString(PanJson.get(it, "name")) ?? "",
            size: PanJson.asInt64(PanJson.get(it, "size")),
            isDir: PanJson.asBool(PanJson.get(it, "dir")) || PanJson.asBool(PanJson.get(it, "is_dir")) || PanJson.asInt64(PanJson.get(it, "file_type")) == 0,
            token: share ? (PanJson.asString(PanJson.get(it, "share_fid_token")) ?? PanJson.asString(PanJson.get(it, "fid_token")) ?? "") : "",
            md5: PanJson.asString(PanJson.get(it, "md5")),
            sha1: PanJson.asString(PanJson.get(it, "sha1")),
            sha256: PanJson.asString(PanJson.get(it, "sha256"))
        )
    }

    private func parseDownloadData(_ data: Any?) -> [DownloadLink] {
        if let arr = PanJson.asArray(data) { return arr.map(normalizeDownload) }
        if let list = PanJson.asArray(PanJson.get(data, "list")) { return list.map(normalizeDownload) }
        if let files = PanJson.asArray(PanJson.get(data, "files")) { return files.map(normalizeDownload) }
        if let d = PanJson.asDict(data) { return [normalizeDownload(d)] }
        return []
    }

    private func normalizeDownload(_ it: Any) -> DownloadLink {
        DownloadLink(
            fid: PanJson.asString(PanJson.get(it, "fid")) ?? "",
            downloadUrl: PanJson.asString(PanJson.get(it, "download_url")) ?? "",
            name: PanJson.asString(PanJson.get(it, "file_name")) ?? "",
            size: PanJson.asInt64(PanJson.get(it, "size")),
            md5: PanJson.asString(PanJson.get(it, "md5")),
            sha1: PanJson.asString(PanJson.get(it, "sha1")),
            sha256: PanJson.asString(PanJson.get(it, "sha256"))
        )
    }

    private func totalScore(_ links: [DownloadLink]) -> Int {
        links.reduce(0) { $0 + max(0, LinkQuality.score($1.downloadUrl)) }
    }
}
