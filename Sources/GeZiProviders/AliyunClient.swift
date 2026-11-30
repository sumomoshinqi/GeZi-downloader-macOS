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
import Security
import GeZiCore

/// Aliyun Drive endpoints & signing constants.
public enum AliyunConstants {
    public static let authBase = "https://auth.aliyundrive.com"
    public static let openAuthBase = "https://open.aliyundrive.com"
    public static let webClientId = "abe7fc1e4df241678bf7d422e0d930da"
    public static let apiBase = "https://api.aliyundrive.com"
    public static let userBase = "https://user.aliyundrive.com"

    public static let referer = "https://www.aliyundrive.com/"
    public static let origin = "https://www.aliyundrive.com"
    public static let downloadReferer = "https://www.alipan.com/"

    public static let apiUa =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 " +
        "(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"

    public static let pageSize = 100
    public static let ownPageSize = 200
    public static let shareTokenHeader = "x-share-token"
    public static let downloadUrlExpireSec = 14400

    public static let deviceSessionPath = "/users/v1/users/device/create_session"
    public static let ownFileListPath = "/adrive/v3/file/list"
    public static let spaceInfoPath = "/v2/databox/get_personal_info"
    public static let fileCopyPath = "/file/copy"
    public static let fileCreatePath = "/adrive/v2/file/createWithFolders"
    public static let transitFolderName = "GeZi"
    public static let batchPath = "/adrive/v4/batch"
    public static let asyncTaskGetPath = "/v2/async_task/get"
    public static let ownDownloadUrlPath = "/v2/file/get_download_url"
    public static let recyclebinTrashPath = "/v2/recyclebin/trash"
    public static let driveMigratePath = "/v2/user/driveMigrate"

    public static let canary = "client=web,app=adrive,version=v6.8.12"
    public static let deviceName = "GeZi-macOS"
    public static let deviceModel = "macOS网页版"
    public static let deviceSessionMinutes = 25
}

/// Aliyun Drive provider with single-flight OAuth refresh_token rotation,
/// secp256k1 device session signing, resource/backup drive migration,
/// share listing, batch v4 transfer + delayed cleanup, and direct link fallback.
public final class AliyunClient: PanProvider {
    private let session: URLSession
    private let apiBase: String
    private let authBase: String
    private let openAuthBase: String
    private let userBase: String

    private let lock = NSLock()
    private var _refreshToken: String
    private var _webAccessToken: String
    private var _accessToken: String = ""
    private var _accessTokenExpiresAt: Date = .distantPast
    private var _driveId: String = ""
    private var _resourceDriveId: String = ""
    private var _accountName: String = ""
    private var _avatarUrl: String = ""
    private var _userId: String = ""
    private var _deviceId: String
    private var _devicePrivateKey: String
    private var _deviceSignature: String = ""
    private var _deviceSessionExpiresAt: Date = .distantPast
    private var _lastError: String = ""
    private var _lastSaveError: String = ""
    private var shareTokens: [String: String] = [:]
    private var tokenRefreshTask: Task<Void, Error>?

    public var onTokenRotated: ((String, String, String) -> Void)?

    public init(
        refreshToken: String = "",
        accessToken: String = "",
        deviceId: String = "",
        devicePrivateKey: String = "",
        apiBase: String? = nil,
        authBase: String? = nil,
        openAuthBase: String? = nil,
        userBase: String? = nil
    ) {
        self._refreshToken = refreshToken
        self._webAccessToken = accessToken
        self._deviceId = deviceId
        self._devicePrivateKey = devicePrivateKey
        if !accessToken.isEmpty {
            self._accessToken = accessToken
            self._accessTokenExpiresAt = Date().addingTimeInterval(90 * 60)
        }
        self.apiBase = (apiBase?.trimmingCharacters(in: CharacterSet(charactersIn: "/"))) ?? AliyunConstants.apiBase
        self.authBase = (authBase?.trimmingCharacters(in: CharacterSet(charactersIn: "/"))) ?? AliyunConstants.authBase
        self.openAuthBase = (openAuthBase?.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
            ?? (authBase?.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
            ?? AliyunConstants.openAuthBase
        self.userBase = (userBase?.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
            ?? (apiBase?.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
            ?? AliyunConstants.userBase

        let cfg = NetworkProxyOptions.makeSessionConfiguration(timeout: 60, maxConnectionsPerHost: 32, acceptCookies: false)
        self.session = URLSession(configuration: cfg)
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    public var kind: PanKind { .aliyun }
    public var displayName: String { "阿里云盘" }

    public var capabilities: PanCapabilities {
        PanCapabilities(
            transferFree: false,
            needsCaptcha: false,
            needsSignature: true,
            supportsPasscode: true,
            supportsSubFolder: true,
            requiresLogin: true,
            note: "支持内嵌登录与自动续期；分享文件自动转存至 GeZi 目录并在下载结束后清理。"
        )
    }

    public var isLoggedIn: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !_refreshToken.isEmpty || !_webAccessToken.isEmpty
    }

    public var accountName: String { lock.withLock { _accountName } }
    public var avatarUrl: String { lock.withLock { _avatarUrl } }
    public var lastError: String { lock.withLock { _lastError } }
    public var refreshToken: String { lock.withLock { _refreshToken } }
    public var accessToken: String { lock.withLock { _accessToken } }
    public var deviceId: String { lock.withLock { _deviceId } }
    public var devicePrivateKey: String { lock.withLock { _devicePrivateKey } }
    public var userId: String { lock.withLock { _userId } }

    private var ownDriveId: String {
        lock.withLock { !_resourceDriveId.isEmpty ? _resourceDriveId : _driveId }
    }

    private func requireOwnDriveId() throws -> String {
        let id = ownDriveId
        guard !id.isEmpty else {
            throw PanApiError("阿里云盘没有取到盘 id（资源盘和备份盘都为空），请重新验证登录态。")
        }
        return id
    }

    // MARK: - Single-flight OAuth Token Refresh

    public func ensureAccessToken() async throws {
        let valid: Bool = lock.withLock {
            !_accessToken.isEmpty && Date() < _accessTokenExpiresAt
        }
        if valid { return }

        let (rt, webAt) = lock.withLock { (_refreshToken, _webAccessToken) }
        if rt.isEmpty {
            if !webAt.isEmpty {
                throw PanApiError("阿里云盘登录已过期：网页只提供了短期令牌（无 refresh_token），请重新登录。")
            }
            throw PanApiError("阿里云盘未登录：缺少 refresh_token。")
        }

        let task: Task<Void, Error> = lock.withLock {
            if let existing = tokenRefreshTask { return existing }
            let t = Task<Void, Error> { [weak self] in
                guard let self else { return }
                defer { self.lock.withLock { self.tokenRefreshTask = nil } }
                try await self.performTokenRefresh()
            }
            tokenRefreshTask = t
            return t
        }
        try await task.value
    }

    private func performTokenRefresh() async throws {
        let (alreadyValid, rt) = lock.withLock {
            (!_accessToken.isEmpty && Date() < _accessTokenExpiresAt, _refreshToken)
        }
        if alreadyValid { return }

        var res: Any? = nil
        var lastErr: String? = nil

        // 1) New web OAuth endpoint
        do {
            let body: [String: Any] = [
                "client_id": AliyunConstants.webClientId,
                "grant_type": "refresh_token",
                "refresh_token": rt,
            ]
            let r = try await postJson(url: openAuthBase + "/oauth/access_token", body: body, allowTokenRefresh: false)
            if let at = PanJson.asString(PanJson.get(r, "access_token")), !at.isEmpty {
                res = r
            }
        } catch {
            lastErr = error.localizedDescription
        }

        // 2) Legacy auth endpoint fallback
        if res == nil {
            do {
                let body: [String: Any] = [
                    "refresh_token": rt,
                    "grant_type": "refresh_token",
                ]
                let r = try await postJson(url: authBase + "/v2/account/token", body: body, allowTokenRefresh: false)
                if let at = PanJson.asString(PanJson.get(r, "access_token")), !at.isEmpty {
                    res = r
                }
            } catch {
                lastErr = error.localizedDescription
            }
        }

        guard let res, let newAccess = PanJson.asString(PanJson.get(res, "access_token")), !newAccess.isEmpty else {
            let msg = lastErr ?? "换 token 请求失败"
            throw PanApiError("阿里云盘刷新登录态失败：\(msg)（refresh_token 可能已过期，需重新登录）。")
        }

        let rotated = PanJson.asString(PanJson.get(res, "refresh_token")) ?? ""
        let driveId = PanJson.asString(PanJson.get(res, "default_drive_id")) ?? ""
        let expiresIn = PanJson.asInt64(PanJson.get(res, "expires_in"))
        let exp = expiresIn > 300 ? Date().addingTimeInterval(TimeInterval(expiresIn - 300)) : Date().addingTimeInterval(60)

        let (finalRt, finalDev, finalKey): (String, String, String) = lock.withLock {
            _accessToken = newAccess
            if !rotated.isEmpty { _refreshToken = rotated }
            if !driveId.isEmpty { _driveId = driveId }
            _accessTokenExpiresAt = exp
            return (_refreshToken, _deviceId, _devicePrivateKey)
        }
        if !rotated.isEmpty {
            onTokenRotated?(finalRt, finalDev, finalKey)
        }
    }

    // MARK: - Device Session (secp256k1)

    public func ensureDeviceSession() async throws {
        let valid: Bool = lock.withLock {
            !_deviceSignature.isEmpty && Date() < _deviceSessionExpiresAt.addingTimeInterval(-60)
        }
        if valid { return }

        try await ensureAccessToken()

        var (privKey, devId, uid, at) = lock.withLock { (_devicePrivateKey, _deviceId, _userId, _accessToken) }
        if privKey.isEmpty { privKey = AliyunSignature.newPrivateKeyHex() }
        if devId.isEmpty { devId = Self.newHexId() }
        lock.withLock {
            _devicePrivateKey = privKey
            _deviceId = devId
        }

        if uid.isEmpty {
            let me = try await postJson(url: apiBase + "/v2/user/get", body: [:], accessToken: at)
            uid = PanJson.asString(PanJson.get(me, "user_id")) ?? ""
            guard !uid.isEmpty else {
                throw PanApiError("阿里云盘未返回账号标识（user_id），无法建立设备会话。")
            }
            let did = PanJson.asString(PanJson.get(me, "default_drive_id")) ?? ""
            lock.withLock {
                _userId = uid
                if !did.isEmpty { _driveId = did }
            }
        }

        let signed = try AliyunSignature.sign(privateKeyHex: privKey, deviceId: devId, userId: uid, nonce: 0)
        let body: [String: Any] = [
            "deviceName": AliyunConstants.deviceName,
            "modelName": AliyunConstants.deviceModel,
            "pubKey": signed.publicKey,
        ]
        at = lock.withLock { _accessToken }
        let res = try await postJson(
            url: apiBase + AliyunConstants.deviceSessionPath,
            body: body,
            accessToken: at,
            deviceId: devId,
            signature: signed.signature
        )
        guard PanJson.asBool(PanJson.get(res, "result")) else {
            let msg = PanJson.asString(PanJson.get(res, "message")) ?? "服务端未返回 result=true"
            throw PanApiError("阿里云盘设备会话创建失败：\(msg)")
        }

        let finalRt = lock.withLock { () -> String in
            _deviceSignature = signed.signature
            _deviceSessionExpiresAt = Date().addingTimeInterval(TimeInterval(AliyunConstants.deviceSessionMinutes * 60))
            return _refreshToken
        }
        onTokenRotated?(finalRt, devId, privKey)
    }

    // MARK: - Validate & Account

    public func validate() async -> (ok: Bool, nick: String) {
        do {
            try await ensureAccessToken()
            let at = lock.withLock { _accessToken }
            let res = try await postJson(url: apiBase + "/v2/user/get", body: [:], accessToken: at)
            let nick = PanJson.asString(PanJson.get(res, "nick_name")) ?? PanJson.asString(PanJson.get(res, "name")) ?? ""
            let avatar = PanJson.asString(PanJson.get(res, "avatar")) ?? PanJson.asString(PanJson.get(res, "avatar_url")) ?? ""
            let uid = PanJson.asString(PanJson.get(res, "user_id")) ?? ""
            let did = PanJson.asString(PanJson.get(res, "default_drive_id")) ?? ""
            var rid = PanJson.asString(PanJson.get(res, "resource_drive_id")) ?? ""

            if rid.isEmpty {
                if let mig = try? await postJson(url: userBase + AliyunConstants.driveMigratePath, body: [:], accessToken: at) {
                    rid = PanJson.asString(PanJson.get(mig, "resource_drive_id")) ?? ""
                    let bak = PanJson.asString(PanJson.get(mig, "backup_drive_id")) ?? ""
                    if !bak.isEmpty { lock.withLock { _driveId = bak } }
                }
            }

            lock.withLock {
                _accountName = nick.isEmpty ? "阿里云盘用户" : nick
                _avatarUrl = avatar
                if !uid.isEmpty { _userId = uid }
                if !did.isEmpty { _driveId = did }
                if !rid.isEmpty { _resourceDriveId = rid }
                _lastError = ""
            }

            try? await ensureDeviceSession()
            return (true, accountName)
        } catch {
            lock.withLock { _lastError = error.localizedDescription }
            return (false, "")
        }
    }

    public func getSpace() async -> PanSpaceInfo {
        do {
            try await ensureDeviceSession()
            let (at, dev, sig) = lock.withLock { (_accessToken, _deviceId, _deviceSignature) }
            let res = try await postJson(
                url: apiBase + AliyunConstants.spaceInfoPath,
                body: [:],
                accessToken: at,
                deviceId: dev,
                signature: sig
            )
            let space = PanJson.get(res, "personal_space_info") ?? res
            return PanSpaceInfo(
                total: PanJson.asInt64(PanJson.get(space, "total_size")),
                used: PanJson.asInt64(PanJson.get(space, "used_size"))
            )
        } catch {
            lock.withLock { _lastError = "容量获取失败：\(error.localizedDescription)" }
            return PanSpaceInfo()
        }
    }

    // MARK: - Share API

    public func getShareToken(shareId: String, passcode: String) async throws -> String {
        guard !shareId.isEmpty else { throw PanApiError("阿里云盘分享 ID 为空。") }
        if let cached = lock.withLock({ shareTokens[shareId] }), !cached.isEmpty {
            return cached
        }
        let res = try await postJson(
            url: apiBase + "/v2/share_link/get_share_token",
            body: ["share_id": shareId, "share_pwd": passcode]
        )
        guard let token = PanJson.asString(PanJson.get(res, "share_token")), !token.isEmpty else {
            let msg = PanJson.asString(PanJson.get(res, "message")) ?? "未返回 share_token"
            let code = PanJson.asString(PanJson.get(res, "code")) ?? ""
            var hint = ""
            if code.lowercased().contains("notfound.sharelink") {
                hint = "（分享链接已失效或被取消）"
            } else if msg.lowercased().contains("password") || msg.contains("密码") {
                hint = "（提取码不正确）"
            }
            throw PanApiError("阿里云盘获取分享凭证失败：\(msg)\(hint)", code: code)
        }
        lock.withLock { shareTokens[shareId] = token }
        return token
    }

    public func listShare(shareRef: PanShareRef, parentFid: String) async throws -> [PanFileEntry] {
        let shareToken = try await getShareToken(shareId: shareRef.shareId, passcode: shareRef.passcode)
        let parent = (parentFid.isEmpty || parentFid == "0") ? "root" : parentFid
        var merged: [PanFileEntry] = []
        var marker = ""

        for _ in 0..<100 {
            let body: [String: Any] = [
                "share_id": shareRef.shareId,
                "parent_file_id": parent,
                "limit": AliyunConstants.pageSize,
                "marker": marker,
                "all": false,
                "fields": "*",
                "url_expire_sec": AliyunConstants.downloadUrlExpireSec,
                "order_by": "name",
                "order_direction": "ASC",
            ]
            let res = try await postJson(
                url: apiBase + "/adrive/v2/file/list_by_share",
                body: body,
                shareToken: shareToken
            )
            let items = PanJson.asArray(PanJson.get(res, "items")) ?? []
            if items.isEmpty { break }
            for it in items {
                merged.append(normalizeEntry(it))
            }
            marker = PanJson.asString(PanJson.get(res, "next_marker")) ?? ""
            if marker.isEmpty { break }
        }
        return merged
    }

    public func probeShare(shareRef: PanShareRef) async -> ShareProbeResult {
        guard !shareRef.shareId.isEmpty else {
            return ShareProbeResult(status: .unknown, reason: "分享 ID 为空")
        }
        do {
            let token = try await getShareToken(shareId: shareRef.shareId, passcode: shareRef.passcode)
            return token.isEmpty
                ? ShareProbeResult(status: .invalid, reason: "链接已失效，或提取码不对")
                : ShareProbeResult(status: .alive)
        } catch let err as PanApiError {
            let m = err.message
            if m.contains("提取码") || m.contains("密码") || m.lowercased().contains("password") {
                return ShareProbeResult(status: .invalid, reason: "提取码不对")
            }
            if m.contains("失效") || m.contains("取消") || m.contains("不存在") || err.code != nil {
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
        let shareToken = try await getShareToken(shareId: shareRef.shareId, passcode: shareRef.passcode)
        var results: [DownloadLink] = []
        var lastErr: String?

        for f in files {
            var url: String? = nil
            var storedFolder: String? = nil
            var fallbackRes: Any? = nil

            // 1) Unless explicitly forced transferFree, try transfer-then-own-link first (reliable)
            if !transferFree {
                let saved = await saveShareFile(shareRef: shareRef, file: f, shareToken: shareToken)
                url = saved.url
                storedFolder = saved.folderId
            }

            // 2) Fallback: direct share link endpoint (no drive_id!)
            if url == nil || url!.isEmpty {
                let body: [String: Any] = [
                    "share_id": shareRef.shareId,
                    "file_id": f.fid,
                    "expire_sec": AliyunConstants.downloadUrlExpireSec,
                ]
                if let r = try? await postJson(
                    url: apiBase + "/v2/file/get_share_link_download_url",
                    body: body,
                    shareToken: shareToken
                ) {
                    fallbackRes = r
                    url = PanJson.asString(PanJson.get(r, "url")) ?? PanJson.asString(PanJson.get(r, "download_url"))
                }
            }

            guard let finalUrl = url, !finalUrl.isEmpty else {
                if let sf = storedFolder {
                    await cleanupStored(ids: [sf])
                }
                let saveErr = lock.withLock { _lastSaveError }
                let msg = saveErr.isEmpty ? "未返回下载地址" : saveErr
                lastErr = "「\(f.name)」取直链失败：\(msg)"
                continue
            }

            // Aliyun content_hash is SHA-1 (never assign to md5!)
            let sha1 = (f.sha1?.isEmpty == false) ? f.sha1 : PanJson.asString(PanJson.get(fallbackRes, "content_hash"))
            results.append(DownloadLink(
                fid: f.fid,
                downloadUrl: finalUrl,
                name: f.name.isEmpty ? (PanJson.asString(PanJson.get(fallbackRes, "name")) ?? f.fid) : f.name,
                size: f.size > 0 ? f.size : PanJson.asInt64(PanJson.get(fallbackRes, "size")),
                md5: f.md5,
                sha1: sha1,
                sha256: f.sha256,
                storedId: storedFolder
            ))
        }

        if results.isEmpty, let lastErr {
            throw PanApiError(lastErr)
        }
        return results
    }

    private func saveShareFile(
        shareRef: PanShareRef,
        file: PanFileEntry,
        shareToken: String
    ) async -> (url: String?, folderId: String?) {
        var folderId: String? = nil
        lock.withLock { _lastSaveError = "" }
        do {
            try await ensureAccessToken()
            if ownDriveId.isEmpty {
                _ = await validate()
            }
            let drive = try requireOwnDriveId()
            try? await ensureDeviceSession()
            let (at, dev, sig) = lock.withLock { (_accessToken, _deviceId, _deviceSignature) }

            let rootGeZi = try await ensureRootFolder(name: AliyunConstants.transitFolderName, driveId: drive)
            let subName = "t_" + String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12))
            let mkRes = try await postJson(
                url: apiBase + AliyunConstants.fileCreatePath,
                body: [
                    "drive_id": drive,
                    "parent_file_id": rootGeZi,
                    "name": subName,
                    "type": "folder",
                    "check_name_mode": "refuse",
                ],
                accessToken: at,
                deviceId: dev,
                signature: sig
            )
            guard let fid = PanJson.asString(PanJson.get(mkRes, "file_id")), !fid.isEmpty else {
                lock.withLock { _lastSaveError = "阿里建临时目录失败" }
                return (nil, nil)
            }
            folderId = fid

            let cpBody: [String: Any] = [
                "share_id": shareRef.shareId,
                "file_id": file.fid,
                "to_drive_id": drive,
                "to_parent_file_id": fid,
                "auto_rename": true,
            ]
            let cpRes = try await postBatch(innerPath: AliyunConstants.fileCopyPath, innerBody: cpBody, shareToken: shareToken)
            let savedId = PanJson.asString(PanJson.get(cpRes, "file_id")) ?? ""

            var finalId = ""
            for attempt in 0..<15 where finalId.isEmpty {
                if attempt > 0 { try await Task.sleep(nanoseconds: 1_000_000_000) }
                let entries = try await listOwnDir(parentId: fid)
                for e in entries where !e.isDir {
                    if !savedId.isEmpty && e.fid == savedId { finalId = e.fid; break }
                    if savedId.isEmpty && e.name == file.name { finalId = e.fid; break }
                }
                if finalId.isEmpty, let firstFile = entries.first(where: { !$0.isDir }) {
                    finalId = firstFile.fid
                }
            }
            guard !finalId.isEmpty else {
                lock.withLock { _lastSaveError = "阿里转存后未在临时目录找到文件" }
                return (nil, folderId)
            }

            let dlRes = try await postJson(
                url: apiBase + AliyunConstants.ownDownloadUrlPath,
                body: [
                    "drive_id": drive,
                    "file_id": finalId,
                    "expire_sec": AliyunConstants.downloadUrlExpireSec,
                ],
                accessToken: at,
                deviceId: dev,
                signature: sig
            )
            let url = PanJson.asString(PanJson.get(dlRes, "url"))
            return (url, folderId)
        } catch {
            lock.withLock { _lastSaveError = "阿里转存异常：\(error.localizedDescription)" }
            return (nil, folderId)
        }
    }

    private func ensureRootFolder(name: String, driveId: String) async throws -> String {
        let (at, dev, sig) = lock.withLock { (_accessToken, _deviceId, _deviceSignature) }
        if let existing = await findRootFolder(name: name, driveId: driveId) { return existing }
        let mkRes = try await postJson(
            url: apiBase + AliyunConstants.fileCreatePath,
            body: [
                "drive_id": driveId,
                "parent_file_id": "root",
                "name": name,
                "type": "folder",
                "check_name_mode": "refuse",
            ],
            accessToken: at,
            deviceId: dev,
            signature: sig
        )
        if let fid = PanJson.asString(PanJson.get(mkRes, "file_id")), !fid.isEmpty { return fid }
        if let found = await findRootFolder(name: name, driveId: driveId) { return found }
        throw PanApiError("无法创建 GeZi 中转目录")
    }

    private func findRootFolder(name: String, driveId: String) async -> String? {
        let (at, dev, sig) = lock.withLock { (_accessToken, _deviceId, _deviceSignature) }
        guard let res = try? await postJson(
            url: apiBase + AliyunConstants.ownFileListPath,
            body: ["drive_id": driveId, "parent_file_id": "root", "limit": 100],
            accessToken: at,
            deviceId: dev,
            signature: sig
        ) else { return nil }
        for it in PanJson.asArray(PanJson.get(res, "items")) ?? [] {
            if PanJson.asString(PanJson.get(it, "name")) == name,
               (PanJson.asString(PanJson.get(it, "type")) ?? "").lowercased() == "folder" {
                return PanJson.asString(PanJson.get(it, "file_id"))
            }
        }
        return nil
    }

    private func postBatch(innerPath: String, innerBody: [String: Any], shareToken: String) async throws -> Any? {
        let (at, dev, sig) = lock.withLock { (_accessToken, _deviceId, _deviceSignature) }
        let batchBody: [String: Any] = [
            "resource": "file",
            "requests": [[
                "id": "0",
                "method": "POST",
                "url": innerPath,
                "headers": ["Content-Type": "application/json"],
                "body": innerBody,
            ]],
        ]
        let batchRes = try await postJson(
            url: apiBase + AliyunConstants.batchPath,
            body: batchBody,
            accessToken: at,
            shareToken: shareToken,
            deviceId: dev,
            signature: sig
        )
        guard let replies = PanJson.asArray(PanJson.get(batchRes, "responses")), let first = replies.first else {
            throw PanApiError("阿里批量接口未返回 responses")
        }
        let status = PanJson.asInt(PanJson.get(first, "status"))
        let body = PanJson.get(first, "body")
        guard (200..<300).contains(status) else {
            let msg = PanJson.asString(PanJson.get(body, "message")) ?? "HTTP \(status)"
            throw PanApiError("阿里批量操作失败（HTTP \(status)）：\(msg)")
        }
        if let asyncTaskId = PanJson.asString(PanJson.get(body, "async_task_id")), !asyncTaskId.isEmpty {
            for attempt in 0..<80 {
                if attempt > 0 { try await Task.sleep(nanoseconds: 500_000_000) }
                let tRes = try await postJson(
                    url: apiBase + AliyunConstants.asyncTaskGetPath,
                    body: ["async_task_id": asyncTaskId],
                    accessToken: at,
                    deviceId: dev,
                    signature: sig
                )
                let state = (PanJson.asString(PanJson.get(tRes, "state")) ?? "").lowercased()
                if state == "succeed" || state == "success" { break }
                if state == "failed" || state == "fail" || state == "cancelled" {
                    throw PanApiError("阿里异步任务失败：\(PanJson.asString(PanJson.get(tRes, "message")) ?? state)")
                }
            }
        }
        return body
    }

    // MARK: - Own Drive & Deletion

    public func listOwnDir(parentId: String) async throws -> [PanFileEntry] {
        try await ensureDeviceSession()
        let drive = try requireOwnDriveId()
        let (at, dev, sig) = lock.withLock { (_accessToken, _deviceId, _deviceSignature) }
        let parent = (parentId.isEmpty || parentId == "0") ? "root" : parentId

        var result: [PanFileEntry] = []
        var marker = ""
        for _ in 0..<200 {
            var body: [String: Any] = [
                "drive_id": drive,
                "parent_file_id": parent,
                "limit": AliyunConstants.ownPageSize,
                "all": false,
                "fields": "*",
                "url_expire_sec": AliyunConstants.downloadUrlExpireSec,
                "order_by": "name",
                "order_direction": "ASC",
            ]
            if !marker.isEmpty { body["marker"] = marker }

            let res = try await postJson(
                url: apiBase + AliyunConstants.ownFileListPath,
                body: body,
                accessToken: at,
                deviceId: dev,
                signature: sig
            )
            for it in PanJson.asArray(PanJson.get(res, "items")) ?? [] {
                result.append(normalizeEntry(it))
            }
            marker = PanJson.asString(PanJson.get(res, "next_marker")) ?? ""
            if marker.isEmpty { break }
        }
        return result
    }

    public func getOwnDownloadLinks(files: [PanFileEntry]) async throws -> [DownloadLink] {
        guard !files.isEmpty else { return [] }
        try await ensureAccessToken()
        let drive = try requireOwnDriveId()
        let (at, dev, sig) = lock.withLock { (_accessToken, _deviceId, _deviceSignature) }

        var links: [DownloadLink] = []
        for f in files {
            let res = try await postJson(
                url: apiBase + AliyunConstants.ownDownloadUrlPath,
                body: [
                    "drive_id": drive,
                    "file_id": f.fid,
                    "expire_sec": AliyunConstants.downloadUrlExpireSec,
                ],
                accessToken: at,
                deviceId: dev.isEmpty ? nil : dev,
                signature: sig.isEmpty ? nil : sig
            )
            guard let url = PanJson.asString(PanJson.get(res, "url")), !url.isEmpty else { continue }
            links.append(DownloadLink(
                fid: f.fid,
                downloadUrl: url,
                name: f.name,
                size: f.size,
                md5: f.md5,
                sha1: f.sha1,
                sha256: f.sha256
            ))
        }
        return links
    }

    public func deleteFiles(ids: [String]) async throws {
        guard !ids.isEmpty else { return }
        try await ensureAccessToken()
        let drive = try requireOwnDriveId()
        let (at, dev, sig) = lock.withLock { (_accessToken, _deviceId, _deviceSignature) }
        var failed = 0
        var firstErr: String?
        for id in ids where !id.isEmpty && id != "root" {
            do {
                _ = try await postJson(
                    url: apiBase + AliyunConstants.recyclebinTrashPath,
                    body: ["drive_id": drive, "file_id": id],
                    accessToken: at,
                    deviceId: dev.isEmpty ? nil : dev,
                    signature: sig.isEmpty ? nil : sig
                )
            } catch {
                failed += 1
                if firstErr == nil { firstErr = error.localizedDescription }
            }
        }
        if failed > 0 {
            throw PanApiError("删除失败 \(failed)/\(ids.count) 项：\(firstErr ?? "未知原因")")
        }
    }

    public func cleanupStored(ids: [String]) async {
        do {
            try await deleteFiles(ids: ids)
        } catch {
            lock.withLock { _lastError = "清理转存临时文件失败：\(error.localizedDescription)" }
        }
    }

    // MARK: - HTTP Core

    private func postJson(
        url: String,
        body: [String: Any],
        accessToken: String? = nil,
        shareToken: String? = nil,
        deviceId: String? = nil,
        signature: String? = nil,
        allowTokenRefresh: Bool = true
    ) async throws -> Any? {
        guard let fullUrl = URL(string: url) else { throw PanApiError("无效 URL") }
        let payload = PanJson.serializeData(body)
        var currentAccess = accessToken
        var refreshedOnce = false
        let maxAttempts = 4

        for attempt in 1...maxAttempts {
            var req = URLRequest(url: fullUrl, timeoutInterval: 60)
            req.httpMethod = "POST"
            req.httpBody = payload
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(AliyunConstants.apiUa, forHTTPHeaderField: "User-Agent")
            req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
            req.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
            req.setValue(AliyunConstants.referer, forHTTPHeaderField: "Referer")
            req.setValue(AliyunConstants.origin, forHTTPHeaderField: "Origin")
            req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
            req.setValue("empty", forHTTPHeaderField: "Sec-Fetch-Dest")
            req.setValue("cors", forHTTPHeaderField: "Sec-Fetch-Mode")
            req.setValue("same-site", forHTTPHeaderField: "Sec-Fetch-Site")

            if let at = currentAccess, !at.isEmpty {
                req.setValue("Bearer \(at)", forHTTPHeaderField: "Authorization")
            }
            if let st = shareToken, !st.isEmpty {
                req.setValue(st, forHTTPHeaderField: AliyunConstants.shareTokenHeader)
            }
            if let dev = deviceId, !dev.isEmpty {
                req.setValue(dev, forHTTPHeaderField: "X-Device-Id")
                req.setValue(AliyunConstants.canary, forHTTPHeaderField: "X-Canary")
                req.setValue(Self.newHexId(), forHTTPHeaderField: "X-Request-Id")
                if let sig = signature, !sig.isEmpty {
                    req.setValue(sig, forHTTPHeaderField: "X-Signature")
                }
            }

            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                throw PanApiError("无效 HTTP 响应")
            }
            let text = String(data: data, encoding: .utf8) ?? ""
            let status = http.statusCode

            if !(200..<300).contains(status) {
                let errObj = PanJson.deserialize(text)
                let emsg = PanJson.asString(PanJson.get(errObj, "message")) ?? ""
                let ecode = PanJson.asString(PanJson.get(errObj, "code")) ?? ""

                let tokenRejected = status == 401 || (status == 403 && ecode.lowercased().contains("token"))
                if tokenRejected && !refreshedOnce && allowTokenRefresh && (currentAccess?.isEmpty == false) {
                    refreshedOnce = true
                    lock.withLock {
                        _accessToken = ""
                        _accessTokenExpiresAt = .distantPast
                    }
                    if (try? await ensureAccessToken()) != nil {
                        currentAccess = lock.withLock { _accessToken }
                        continue
                    }
                }

                let retriable = status == 429 || status >= 500 || ecode.lowercased().contains("blockexception")
                if retriable && attempt < maxAttempts {
                    try await Task.sleep(nanoseconds: UInt64(1000 * (1 << (attempt - 1))) * 1_000_000)
                    continue
                }
                if retriable {
                    throw PanApiError("阿里云盘限流（\(ecode)）：\(emsg.isEmpty ? "请求过于频繁" : emsg)", code: ecode, httpStatus: status)
                }
                if !emsg.isEmpty {
                    throw PanApiError("阿里云盘返回错误（\(ecode)）：\(emsg)", code: ecode, httpStatus: status)
                }
                throw PanApiError("阿里云盘接口返回 HTTP \(status)：\(PanJson.truncate(text, max: 200))", httpStatus: status)
            }

            guard let obj = PanJson.deserialize(text) else {
                throw PanApiError("阿里云盘接口返回无法解析：\(PanJson.truncate(text, max: 200))")
            }
            return obj
        }
        throw PanApiError("阿里云盘请求失败")
    }

    private func normalizeEntry(_ it: Any) -> PanFileEntry {
        let type = (PanJson.asString(PanJson.get(it, "type")) ?? "").lowercased()
        let fid = PanJson.asString(PanJson.get(it, "file_id")) ?? ""
        return PanFileEntry(
            fid: fid,
            name: PanJson.asString(PanJson.get(it, "name")) ?? "",
            size: PanJson.asInt64(PanJson.get(it, "size")),
            isDir: type == "folder",
            token: fid,
            sha1: PanJson.asString(PanJson.get(it, "content_hash"))
        )
    }

    public static func newHexId() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}
