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
import CryptoKit
import Security
import GeZiCore

/// Xunlei Cloud Drive constants (Web + Android App protocols).
public enum XunleiConstants {
    public static let apiBase = "https://api-pan.xunlei.com"
    public static let authBase = "https://xluser-ssl.xunlei.com"
    public static let referer = "https://pan.xunlei.com/"
    public static let origin = "https://pan.xunlei.com"

    public static let apiUa =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 " +
        "(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"

    public static let desktopUa =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 " +
        "(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    public static let desktopSecChUa = "\"Google Chrome\";v=\"131\", \"Chromium\";v=\"131\", \"Not_A Brand\";v=\"24\""
    public static let desktopSecChUaMobile = "?0"
    public static let desktopSecChUaPlatform = "\"Windows\""

    public static let clientVersion = "8.31.0.9726"
    public static let captchaTokenHeader = "x-captcha-token"
    public static let authorizationHeader = "Authorization"
    public static let pageSize = 100

    public static let shareRootPath = "/drive/v1/share"
    public static let shareDetailPath = "/drive/v1/share/detail"
    public static let shareRestorePath = "/drive/v1/share/restore"
    public static let filesPath = "/drive/v1/files"
    public static let batchDeletePath = "/drive/v1/files:batchDelete"
    public static let notTrashedFilter = #"{"trashed":{"eq":false}}"#
    public static let tempFolderName = "GeZi"

    public static let deviceIdParam = "device_id"
    public static let clientIdParam = "client_id"
    public static let clientId = "Xqp0kJBXWhwaTpB6"
    public static let webClientId = clientId

    public static let appClientId = "Xp6vsxz_7IYVw2BB"
    public static let appClientSecret = "Xp6vsy4tN9toTVdMSpomVdXpRmES"
    public static let appVersion = "8.31.0.9726"
    public static let appPackageName = "com.xunlei.downloadprovider"
    public static let deviceSignSalt = "4034a062aaa22f906fca4fefe9fb3a3021"
    public static let smsSdkVersion = "231500"
    public static let passwordSdkVersion = "513006"

    public static let appUa =
        "ANDROID-com.xunlei.downloadprovider/8.31.0.9726 netWorkType/5G appid/40 " +
        "deviceName/Xiaomi_M2004j7ac deviceModel/M2004J7AC OSVersion/12 " +
        "protocolVersion/301 platformVersion/10 sdkVersion/512000 " +
        "Oauth2Client/0.9 (Linux 4_14_186-perf-gddfs8vbb238b) (JAVA 0)"

    public static let captchaSalts: [String] = [
        "9uJNVj/wLmdwKrJaVj/omlQ",
        "Oz64Lp0GigmChHMf/6TNfxx7O9PyopcczMsnf",
        "Eb+L7Ce+Ej48u",
        "jKY0",
        "ASr0zCl6v8W4aidjPK5KHd1Lq3t+vBFf41dqv5+fnOd",
        "wQlozdg6r1qxh0eRmt3QgNXOvSZO6q/GXK",
        "gmirk+ciAvIgA/cxUUCema47jr/YToixTT+Q6O",
        "5IiCoM9B1/788ntB",
        "P07JH0h6qoM6TSUAK2aL9T5s2QBVeY9JWvalf",
        "+oK0AN",
    ]
}

/// Xunlei protocol signatures (`deviceSign`, 10-round MD5 `captchaSign`, and `xlrec:` packed web records).
public enum XunleiProtocol {
    public static let recordPrefix = "xlrec:"

    public struct WebRecord: Equatable, Sendable {
        public let accessToken: String
        public let refreshToken: String
        public let sub: String
        public let deviceId: String
        public let captchaToken: String

        public init(accessToken: String, refreshToken: String, sub: String, deviceId: String, captchaToken: String) {
            self.accessToken = accessToken
            self.refreshToken = refreshToken
            self.sub = sub
            self.deviceId = deviceId
            self.captchaToken = captchaToken
        }
    }

    public static func buildRecord(
        accessToken: String,
        refreshToken: String,
        sub: String,
        deviceId: String,
        captchaToken: String
    ) -> String {
        func clean(_ v: String) -> String {
            v.replacingOccurrences(of: "|", with: "")
                .replacingOccurrences(of: "\r", with: "")
                .replacingOccurrences(of: "\n", with: "")
                .trimmingCharacters(in: .whitespaces)
        }
        return recordPrefix + [accessToken, refreshToken, sub, deviceId, captchaToken].map(clean).joined(separator: "|")
    }

    public static func parseRecord(_ text: String) -> WebRecord? {
        guard text.hasPrefix(recordPrefix) else { return nil }
        let body = String(text.dropFirst(recordPrefix.count))
        let parts = body.components(separatedBy: "|")
        func at(_ i: Int) -> String { i < parts.count ? parts[i] : "" }
        return WebRecord(
            accessToken: at(0),
            refreshToken: at(1),
            sub: at(2),
            deviceId: at(3),
            captchaToken: at(4)
        )
    }

    public static func newIdentifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    public static func isIdentifier(_ value: String) -> Bool {
        guard value.count == 32 else { return false }
        return value.unicodeScalars.allSatisfy { s in
            let v = s.value
            return (v >= 0x30 && v <= 0x39) || (v >= 0x61 && v <= 0x66)
        }
    }

    /// `"div101." + deviceId + md5(sha1(deviceId + appPackageName + salt))` (fixed 71 chars for 32-hex deviceId).
    public static func deviceSign(deviceId: String) -> String {
        let inner = deviceId + XunleiConstants.appPackageName + XunleiConstants.deviceSignSalt
        let sha1Hex = sha1(inner)
        return "div101.\(deviceId)\(md5(sha1Hex))"
    }

    /// 10-round chained MD5 signature prefixed with `"1."`.
    public static func captchaSign(deviceId: String, timestamp: String) -> String {
        var digest = XunleiConstants.appClientId + XunleiConstants.appVersion
            + XunleiConstants.appPackageName + deviceId + timestamp
        for salt in XunleiConstants.captchaSalts {
            digest = md5(digest + salt)
        }
        return "1.\(digest)"
    }

    public static func peerId(for deviceId: String) -> String {
        md5("gezi-peer:\(deviceId)")
    }

    public static func nowTimestamp() -> String {
        String(Int64(Date().timeIntervalSince1970 * 1000))
    }

    public static func baseBody(deviceId: String, sdkVersion: String, creditKey: String = "") -> [String: Any] {
        [
            "protocolVersion": "301",
            "sequenceNo": String(Int.random(in: 10_000_000...99_999_999)),
            "platformVersion": "10",
            "isCompressed": "0",
            "appid": "40",
            "clientVersion": XunleiConstants.appVersion,
            "peerID": peerId(for: deviceId),
            "appName": "ANDROID-" + XunleiConstants.appPackageName,
            "sdkVersion": sdkVersion,
            "devicesign": deviceSign(deviceId: deviceId),
            "netWorkType": "WIFI",
            "providerName": "NONE",
            "deviceModel": "M2004J7AC",
            "deviceName": "Xiaomi_M2004j7ac",
            "OSVersion": "12",
            "creditkey": creditKey,
            "hl": "zh-CN",
        ]
    }

    public static func sha1(_ text: String) -> String {
        let dig = Insecure.SHA1.hash(data: Data(text.utf8))
        return dig.map { String(format: "%02x", $0) }.joined()
    }

    public static func md5(_ text: String) -> String {
        let dig = Insecure.MD5.hash(data: Data(text.utf8))
        return dig.map { String(format: "%02x", $0) }.joined()
    }

    /// Normalizes Xunlei cookie `deviceid` (`div101.<64hex>` -> first 32 chars after dot).
    public static func normalizeCookieDeviceId(_ raw: String?) -> String? {
        guard let raw else { return nil }
        var d = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !d.isEmpty else { return nil }
        if let dot = d.firstIndex(of: "."), d.count > 32 {
            d = String(d[d.index(after: dot)...])
        }
        if d.count > 32 { d = String(d.prefix(32)) }
        return d.isEmpty ? nil : d
    }

    /// Parses JavaScript `Date.parse`-compatible Xunlei `expires_at` strings
    /// (both ISO8601 and `Sun Nov 15 2026 13:06:05 GMT+0800 (中国标准时间)`).
    public static func parseJsExpiresAt(_ raw: String?) -> Date? {
        guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: s) { return d }
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: s) { return d }

        // Strip trailing parenthesized timezone description e.g. "(中国标准时间)"
        if let paren = s.firstIndex(of: "("), s.hasSuffix(")") {
            s = String(s[..<paren]).trimmingCharacters(in: .whitespaces)
        }
        // Normalize "GMT+0800" -> "+0800"
        s = s.replacingOccurrences(of: "GMT+", with: "+").replacingOccurrences(of: "GMT-", with: "-")
        if s.hasSuffix("GMT") {
            s = String(s.dropLast(3)).trimmingCharacters(in: .whitespaces) + " +0000"
        }

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        for fmt in ["EEE MMM dd yyyy HH:mm:ss Z", "MMM dd yyyy HH:mm:ss Z", "yyyy-MM-dd HH:mm:ss Z"] {
            df.dateFormat = fmt
            if let d = df.date(from: s) { return d }
        }
        return nil
    }
}

/// Xunlei account login & token refresh service (App SMS / Password + Web refresh_token renewal).
public final class XunleiLoginService {
    public struct LoginResult: Equatable, Sendable {
        public let accessToken: String
        public let refreshToken: String
        public let nickName: String
        public let userId: String

        public var ok: Bool { !accessToken.isEmpty }
    }

    public let deviceId: String
    private let authBase: String
    private let session: URLSession
    private var creditKey: String = ""
    private var smsToken: String = ""
    private var pendingMobile: String = ""
    public private(set) var lastError: String = ""

    public init(deviceId: String? = nil, authBase: String? = nil) {
        if let dev = deviceId, XunleiProtocol.isIdentifier(dev) {
            self.deviceId = dev
        } else {
            self.deviceId = XunleiProtocol.newIdentifier()
        }
        self.authBase = (authBase?.trimmingCharacters(in: CharacterSet(charactersIn: "/"))) ?? XunleiConstants.authBase
        let cfg = NetworkProxyOptions.makeSessionConfiguration(timeout: 30, maxConnectionsPerHost: 8, acceptCookies: false)
        self.session = URLSession(configuration: cfg)
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    public static func normalizeMobile(_ value: String) -> String {
        var digits = value.filter(\.isNumber)
        if digits.count == 13 && digits.hasPrefix("86") {
            digits = String(digits.dropFirst(2))
        }
        return digits
    }

    public static func isMobile(_ value: String) -> Bool {
        let d = normalizeMobile(value)
        return d.count == 11 && d.first == "1"
    }

    public func sendSms(mobile: String) async -> Bool {
        lastError = ""
        creditKey = ""
        smsToken = ""
        guard Self.isMobile(mobile) else {
            lastError = "请输入正确的手机号（11 位，1 开头）。"
            return false
        }
        let digits = Self.normalizeMobile(mobile)
        var body = XunleiProtocol.baseBody(deviceId: deviceId, sdkVersion: XunleiConstants.smsSdkVersion)
        body["mobile"] = digits
        body["register"] = "0"
        do {
            let res = try await postApp(path: "/xluser.core.login/v3/sendsms", body: body, agent: "android-ok-http-client/xl-acc-sdk/version-5.0.12.512000")
            let errCode = PanJson.asString(PanJson.get(res, "errorCode")) ?? ""
            let err = PanJson.asString(PanJson.get(res, "error")) ?? ""
            let ck = PanJson.asString(PanJson.get(res, "creditkey")) ?? ""
            guard (errCode.isEmpty || errCode == "0") && (err.isEmpty || err == "success") && !ck.isEmpty else {
                lastError = describe(res, fallback: "短信发送失败，请稍后重试。")
                return false
            }
            creditKey = ck
            smsToken = PanJson.asString(PanJson.get(res, "token")) ?? ""
            pendingMobile = digits
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    public func verifySms(code: String) async -> LoginResult? {
        lastError = ""
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 4 && trimmed.count <= 8 else {
            lastError = "请输入正确的短信验证码。"
            return nil
        }
        guard !creditKey.isEmpty else {
            lastError = "验证已失效，请重新发送验证码。"
            return nil
        }
        var body = XunleiProtocol.baseBody(deviceId: deviceId, sdkVersion: XunleiConstants.smsSdkVersion, creditKey: creditKey)
        body["mobile"] = pendingMobile
        body["smsCode"] = trimmed
        body["token"] = smsToken
        body["register"] = "0"
        do {
            let res = try await postApp(path: "/xluser.core.login/v3/smslogin", body: body, agent: "android-ok-http-client/xl-acc-sdk/version-5.0.12.512000")
            return try await finishLogin(res, userName: pendingMobile)
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    public func loginWithPassword(userName: String, password: String) async -> LoginResult? {
        lastError = ""
        let account = userName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !account.isEmpty, !password.isEmpty else {
            lastError = "请输入账号和密码。"
            return nil
        }
        var body = XunleiProtocol.baseBody(deviceId: deviceId, sdkVersion: XunleiConstants.passwordSdkVersion)
        body["userName"] = account
        body["passWord"] = password
        body["verifyKey"] = ""
        body["verifyCode"] = ""
        body["isMd5Pwd"] = "0"
        do {
            let res = try await postApp(path: "/xluser.core.login/v3/login", body: body, agent: "android-ok-http-client/xl-acc-sdk/version-5.0.13.513006")
            return try await finishLogin(res, userName: account)
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    public func refreshAppToken(_ refreshToken: String) async -> LoginResult? {
        lastError = ""
        guard !refreshToken.isEmpty, let url = URL(string: authBase + "/v1/auth/token") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 30)
        req.httpMethod = "POST"
        req.setValue(XunleiConstants.appUa, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Accept")
        req.setValue(XunleiConstants.appClientId, forHTTPHeaderField: "X-Client-Id")
        req.setValue(deviceId, forHTTPHeaderField: "X-Device-Id")
        req.setValue(XunleiConstants.appVersion, forHTTPHeaderField: "X-Client-Version")
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        var comps = URLComponents()
        comps.queryItems = [
            URLQueryItem(name: "client_id", value: XunleiConstants.appClientId),
            URLQueryItem(name: "client_secret", value: XunleiConstants.appClientSecret),
            URLQueryItem(name: "grant_type", value: "refresh_token"),
            URLQueryItem(name: "refresh_token", value: refreshToken),
        ]
        req.httpBody = comps.percentEncodedQuery?.data(using: .utf8)

        return await parseRefreshResponse(req: req, fallbackRefreshToken: refreshToken)
    }

    public func refreshWebToken(_ refreshToken: String, webDeviceId: String) async -> LoginResult? {
        lastError = ""
        guard !refreshToken.isEmpty, let url = URL(string: authBase + "/v1/auth/token") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 30)
        req.httpMethod = "POST"
        req.setValue(XunleiConstants.desktopUa, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue("https://pan.xunlei.com", forHTTPHeaderField: "Origin")
        req.setValue("https://pan.xunlei.com/", forHTTPHeaderField: "Referer")
        req.setValue(XunleiConstants.webClientId, forHTTPHeaderField: "X-Client-Id")
        let dev = webDeviceId.isEmpty ? deviceId : webDeviceId
        if !dev.isEmpty { req.setValue(dev, forHTTPHeaderField: "X-Device-Id") }
        req.setValue(XunleiConstants.desktopSecChUa, forHTTPHeaderField: "Sec-Ch-Ua")
        req.setValue(XunleiConstants.desktopSecChUaMobile, forHTTPHeaderField: "Sec-Ch-Ua-Mobile")
        req.setValue(XunleiConstants.desktopSecChUaPlatform, forHTTPHeaderField: "Sec-Ch-Ua-Platform")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = PanJson.serializeData([
            "grant_type": "refresh_token",
            "client_id": XunleiConstants.webClientId,
            "refresh_token": refreshToken,
        ])

        return await parseRefreshResponse(req: req, fallbackRefreshToken: refreshToken)
    }

    private func parseRefreshResponse(req: URLRequest, fallbackRefreshToken: String) async -> LoginResult? {
        do {
            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let obj = PanJson.deserialize(data)
            guard (200..<300).contains(code), let obj else {
                lastError = "刷新迅雷令牌失败（HTTP \(code)）：\(describe(obj, fallback: "服务端未给出原因"))"
                return nil
            }
            let at = PanJson.asString(PanJson.get(obj, "access_token")) ?? PanJson.asString(PanJson.get(obj, "accessToken")) ?? ""
            let rt = PanJson.asString(PanJson.get(obj, "refresh_token")) ?? PanJson.asString(PanJson.get(obj, "refreshToken")) ?? ""
            guard !at.isEmpty else {
                lastError = describe(obj, fallback: "刷新迅雷令牌失败。")
                return nil
            }
            return LoginResult(accessToken: at, refreshToken: rt.isEmpty ? fallbackRefreshToken : rt, nickName: "", userId: "")
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    private func finishLogin(_ login: Any?, userName: String) async throws -> LoginResult? {
        let errCode = PanJson.asString(PanJson.get(login, "errorCode")) ?? ""
        let err = PanJson.asString(PanJson.get(login, "error")) ?? ""
        let sessionId = PanJson.asString(PanJson.get(login, "sessionID")) ?? ""
        let verifyType = PanJson.asString(PanJson.get(login, "verifyType")) ?? ""

        guard (errCode == "0" || errCode.isEmpty || err == "success") && !sessionId.isEmpty else {
            if err == "review_panel" || errCode == "1007" || !verifyType.isEmpty {
                lastError = "迅雷要求安全验证，请改用「内嵌登录」。"
            } else {
                lastError = describe(login, fallback: "登录失败，请检查账号、密码或验证码。")
            }
            return nil
        }

        let userId = PanJson.asString(PanJson.get(login, "userID")) ?? ""
        let nickName = PanJson.asString(PanJson.get(login, "nickName")) ?? ""
        let ts = XunleiProtocol.nowTimestamp()
        let captchaBody: [String: Any] = [
            "action": "POST:/auth/signin/token",
            "captcha_token": "",
            "client_id": XunleiConstants.appClientId,
            "device_id": deviceId,
            "meta": [
                "username": userName,
                "client_version": XunleiConstants.appVersion,
                "package_name": XunleiConstants.appPackageName,
                "timestamp": ts,
                "captcha_sign": XunleiProtocol.captchaSign(deviceId: deviceId, timestamp: ts),
                "user_id": userId,
            ],
            "redirect_uri": "xlaccsdk01://xunlei.com/callback?state=harbor",
        ]
        let capRes = try await postApp(path: "/v1/shield/captcha/init", body: captchaBody, agent: XunleiConstants.appUa)
        let capToken = PanJson.asString(PanJson.get(capRes, "captcha_token")) ?? ""
        guard !capToken.isEmpty else {
            lastError = describe(capRes, fallback: "安全验证初始化失败，请重试。")
            return nil
        }

        let tokenBody: [String: Any] = [
            "client_id": XunleiConstants.appClientId,
            "client_secret": XunleiConstants.appClientSecret,
            "provider": "access_end_point_token",
            "signin_token": sessionId,
        ]
        let tokRes = try await postApp(path: "/v1/auth/signin/token", body: tokenBody, agent: XunleiConstants.appUa, captchaToken: capToken)
        let at = PanJson.asString(PanJson.get(tokRes, "access_token")) ?? PanJson.asString(PanJson.get(tokRes, "accessToken")) ?? ""
        let rt = PanJson.asString(PanJson.get(tokRes, "refresh_token")) ?? PanJson.asString(PanJson.get(tokRes, "refreshToken")) ?? ""
        guard !at.isEmpty else {
            lastError = describe(tokRes, fallback: "登录凭证获取失败。")
            return nil
        }
        return LoginResult(accessToken: at, refreshToken: rt, nickName: nickName, userId: userId)
    }

    private func postApp(path: String, body: [String: Any], agent: String, captchaToken: String? = nil) async throws -> Any? {
        guard let url = URL(string: authBase + path) else { throw PanApiError("无效 URL") }
        var req = URLRequest(url: url, timeoutInterval: 30)
        req.httpMethod = "POST"
        req.setValue(agent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Accept")
        req.setValue(XunleiConstants.appClientId, forHTTPHeaderField: "X-Client-Id")
        req.setValue(deviceId, forHTTPHeaderField: "X-Device-Id")
        req.setValue(XunleiConstants.appVersion, forHTTPHeaderField: "X-Client-Version")
        if let cap = captchaToken, !cap.isEmpty {
            req.setValue(cap, forHTTPHeaderField: "X-Captcha-Token")
        }
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = PanJson.serializeData(body)

        let (data, resp) = try await session.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if status == 408 || status == 429 || status >= 500 {
            throw PanApiError("迅雷登录服务暂不可用（HTTP \(status)）")
        }
        guard let obj = PanJson.deserialize(data) else {
            throw PanApiError("迅雷登录响应无法解析（HTTP \(status)）")
        }
        return obj
    }

    private func describe(_ res: Any?, fallback: String) -> String {
        let m = PanJson.asString(PanJson.get(res, "errorDesc"))
            ?? PanJson.asString(PanJson.get(res, "error_description"))
            ?? PanJson.asString(PanJson.get(res, "message")) ?? ""
        return m.isEmpty ? fallback : m
    }
}

/// Xunlei Cloud Drive provider with automatic captcha_token recovery, JWT aud/sub extraction,
/// share listing & restore-to-GeZi transfer flow, and accelerated PLAY direct links.
public final class XunleiClient: PanProvider {
    private let session: URLSession
    private let apiBase: String
    private let authBase: String
    private let panToken: String

    private let lock = NSLock()
    private var _captchaToken: String
    private var _deviceId: String
    private var _clientId: String = ""
    private var _userId: String = ""
    private var _accountName: String = ""
    private var _avatarUrl: String = ""
    private var _lastError: String = ""
    private var _lastCaptchaError: String = ""
    private var sharePassCodeTokens: [String: String] = [:]

    /// Optional UI-injected WKWebView web-captcha fetcher `(clientId) -> (captcha, deviceId, altDeviceId)`.
    public var captchaRefresher: ((String) async -> (captcha: String?, deviceId: String?, altDeviceId: String?))?

    public init(
        panToken: String = "",
        captchaToken: String = "",
        deviceId: String = "",
        apiBase: String? = nil,
        authBase: String? = nil
    ) {
        self.panToken = panToken
        self._captchaToken = captchaToken
        self._deviceId = deviceId
        self.apiBase = (apiBase?.trimmingCharacters(in: CharacterSet(charactersIn: "/"))) ?? XunleiConstants.apiBase
        self.authBase = (authBase?.trimmingCharacters(in: CharacterSet(charactersIn: "/"))) ?? XunleiConstants.authBase

        let cfg = NetworkProxyOptions.makeSessionConfiguration(timeout: 60, maxConnectionsPerHost: 32, acceptCookies: false)
        self.session = URLSession(configuration: cfg)
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    public var kind: PanKind { .xunlei }
    public var displayName: String { "迅雷云盘" }

    public var capabilities: PanCapabilities {
        PanCapabilities(
            transferFree: false,
            needsCaptcha: true,
            needsSignature: false,
            supportsPasscode: true,
            supportsSubFolder: true,
            requiresLogin: true,
            note: "自动获取验证码 token，分享文件自动转存至 GeZi 目录并在下载结束后清理。"
        )
    }

    public var isLoggedIn: Bool { !panToken.isEmpty }
    public var accountName: String { lock.withLock { _accountName } }
    public var avatarUrl: String { lock.withLock { _avatarUrl } }
    public var lastError: String { lock.withLock { _lastError } }
    public var currentDeviceId: String { lock.withLock { _deviceId } }
    public var currentCaptchaToken: String { lock.withLock { _captchaToken } }

    public func setCaptchaToken(_ token: String) {
        lock.withLock { _captchaToken = token }
    }

    // MARK: - Validate & Quota

    public func validate() async -> (ok: Bool, nick: String) {
        guard !panToken.isEmpty else {
            lock.withLock { _lastError = "缺少 pan_token" }
            return (false, "")
        }
        do {
            let res = try await getJson(url: apiBase + "/drive/v1/about", query: fileQuery())
            let name = PanJson.asString(PanJson.get(res, "name"))
                ?? PanJson.asString(PanJson.get(res, "nick_name"))
                ?? PanJson.asString(PanJson.get(res, "user_name")) ?? ""
            let err = PanJson.asString(PanJson.get(res, "error_description"))
                ?? PanJson.asString(PanJson.get(res, "error")) ?? ""
            if !err.isEmpty && name.isEmpty {
                lock.withLock { _lastError = err }
                return (false, "")
            }
            let user = PanJson.get(res, "user")
            let avatar = PanJson.asString(PanJson.get(res, "icon"))
                ?? PanJson.asString(PanJson.get(res, "avatar"))
                ?? PanJson.asString(PanJson.get(user, "icon"))
                ?? PanJson.asString(PanJson.get(user, "avatar")) ?? ""
            let finalNick = name.isEmpty ? "迅雷用户" : name
            lock.withLock {
                _accountName = finalNick
                _avatarUrl = avatar
                _lastError = ""
            }
            return (true, finalNick)
        } catch {
            let msg = error.localizedDescription
            if msg.lowercased().contains("captcha") || msg.contains("验证码") {
                if (try? await listOwnDir(parentId: "")) != nil {
                    lock.withLock {
                        _lastError = ""
                        if _accountName.isEmpty { _accountName = "迅雷用户" }
                    }
                    return (true, accountName)
                }
            }
            lock.withLock { _lastError = msg }
            return (false, "")
        }
    }

    public func getSpace() async -> PanSpaceInfo {
        guard !panToken.isEmpty else { return PanSpaceInfo() }
        do {
            let res = try await getJson(url: apiBase + "/drive/v1/about", query: fileQuery())
            var total = PanJson.asInt64(PanJson.getPath(res, "quota", "limit"))
            var used = PanJson.asInt64(PanJson.getPath(res, "quota", "usage"))
            if total <= 0 { total = PanJson.asInt64(PanJson.get(res, "space")) }
            if used <= 0 { used = PanJson.asInt64(PanJson.get(res, "space_used")) }
            if total <= 0, let quotas = PanJson.asDict(PanJson.get(res, "quotas")) {
                for (_, val) in quotas {
                    let ql = PanJson.asInt64(PanJson.get(val, "limit"))
                    if ql > 0 {
                        total += ql
                        used += PanJson.asInt64(PanJson.get(val, "usage"))
                    }
                }
            }
            return PanSpaceInfo(total: total, used: used)
        } catch {
            lock.withLock { _lastError = "容量获取失败：\(error.localizedDescription)" }
            return PanSpaceInfo()
        }
    }

    // MARK: - Share API

    public func listShare(shareRef: PanShareRef, parentFid: String) async throws -> [PanFileEntry] {
        let parent = (parentFid.isEmpty || parentFid == "0") ? "" : parentFid
        let isRoot = parent.isEmpty
        var merged: [PanFileEntry] = []
        var seen = Set<String>()
        var pageToken = ""

        for _ in 0..<100 {
            var query: [String: String] = [
                "share_id": shareRef.shareId,
                "limit": "\(XunleiConstants.pageSize)",
                "page_token": pageToken,
                XunleiConstants.deviceIdParam: currentDeviceId,
                XunleiConstants.clientIdParam: resolveClientId(),
            ]
            let url: String
            if isRoot {
                query["pass_code"] = shareRef.passcode
                url = apiBase + XunleiConstants.shareRootPath
            } else {
                query["parent_id"] = parent
                var pct = lock.withLock { sharePassCodeTokens[shareRef.shareId] ?? "" }
                if pct.isEmpty {
                    await primeSharePassCodeToken(shareRef: shareRef)
                    pct = lock.withLock { sharePassCodeTokens[shareRef.shareId] ?? "" }
                }
                query["pass_code_token"] = pct
                url = apiBase + XunleiConstants.shareDetailPath
            }

            let res = try await getJson(url: url, query: query)
            if isRoot {
                let status = PanJson.asString(PanJson.get(res, "share_status")) ?? ""
                if status == "PASS_CODE_EMPTY" { throw PanApiError("该迅雷分享需要提取码，请在提取码框中填写。") }
                if status == "PASS_CODE_NEED" { throw PanApiError("该迅雷分享需要提取码。") }
                if status == "PASS_CODE_ERROR" { throw PanApiError("迅雷分享提取码错误。") }
                if let pct = PanJson.asString(PanJson.get(res, "pass_code_token")), !pct.isEmpty {
                    lock.withLock { sharePassCodeTokens[shareRef.shareId] = pct }
                }
            }

            guard let files = PanJson.asArray(PanJson.get(res, "files")) ?? PanJson.asArray(PanJson.get(res, "list")) else {
                let msg = PanJson.asString(PanJson.get(res, "error_description"))
                    ?? PanJson.asString(PanJson.get(res, "message"))
                    ?? PanJson.asString(PanJson.get(res, "error")) ?? "未返回文件列表"
                throw PanApiError("迅雷云盘读取分享失败：\(msg)")
            }

            var added = 0
            for it in files {
                let e = normalizeEntry(it)
                if !e.fid.isEmpty && !seen.insert(e.fid).inserted { continue }
                merged.append(e)
                added += 1
            }
            pageToken = PanJson.asString(PanJson.get(res, "next_page_token")) ?? ""
            if added == 0 || pageToken.isEmpty { break }
        }
        return merged
    }

    public func probeShare(shareRef: PanShareRef) async -> ShareProbeResult {
        guard !shareRef.shareId.isEmpty else {
            return ShareProbeResult(status: .unknown, reason: "分享 ID 为空")
        }
        do {
            let query: [String: String] = [
                "share_id": shareRef.shareId,
                "pass_code": shareRef.passcode,
                "limit": "1",
                "page_token": "",
                XunleiConstants.deviceIdParam: currentDeviceId,
                XunleiConstants.clientIdParam: resolveClientId(),
            ]
            let res = try await getJson(url: apiBase + XunleiConstants.shareRootPath, query: query)
            let status = PanJson.asString(PanJson.get(res, "share_status")) ?? ""
            if status == "PASS_CODE_ERROR" { return ShareProbeResult(status: .invalid, reason: "提取码不对") }
            if status == "PASS_CODE_EMPTY" || status == "PASS_CODE_NEED" {
                return ShareProbeResult(status: .unknown, reason: "需要提取码才能判断")
            }
            let err = PanJson.asString(PanJson.get(res, "error_description")) ?? PanJson.asString(PanJson.get(res, "error")) ?? ""
            if !err.isEmpty && PanJson.asArray(PanJson.get(res, "files")) == nil {
                return ShareProbeResult(status: .invalid, reason: "链接已失效")
            }
            return ShareProbeResult(status: .alive)
        } catch let err as PanApiError {
            let m = err.message
            if m.contains("提取码") || m.lowercased().contains("pass_code") {
                return ShareProbeResult(status: .invalid, reason: "提取码不对")
            }
            if m.contains("失效") || m.contains("不存在") || m.contains("取消") {
                return ShareProbeResult(status: .invalid, reason: "链接已失效")
            }
            return ShareProbeResult(status: .unknown, reason: "网络没通，暂时判断不了")
        } catch {
            return ShareProbeResult(status: .unknown, reason: "网络没通，暂时判断不了")
        }
    }

    private func primeSharePassCodeToken(shareRef: PanShareRef) async {
        let query: [String: String] = [
            "share_id": shareRef.shareId,
            "pass_code": shareRef.passcode,
            "limit": "1",
            "page_token": "",
            XunleiConstants.deviceIdParam: currentDeviceId,
            XunleiConstants.clientIdParam: resolveClientId(),
        ]
        if let res = try? await getJson(url: apiBase + XunleiConstants.shareRootPath, query: query),
           let pct = PanJson.asString(PanJson.get(res, "pass_code_token")), !pct.isEmpty {
            lock.withLock { sharePassCodeTokens[shareRef.shareId] = pct }
        }
    }

    // MARK: - Share Transfer & Download Links

    public func getShareDownloadLinks(
        shareRef: PanShareRef,
        files: [PanFileEntry],
        transferFree: Bool
    ) async throws -> [DownloadLink] {
        guard !files.isEmpty else { return [] }
        var pct = lock.withLock { sharePassCodeTokens[shareRef.shareId] ?? "" }
        if pct.isEmpty {
            await primeSharePassCodeToken(shareRef: shareRef)
            pct = lock.withLock { sharePassCodeTokens[shareRef.shareId] ?? "" }
        }

        let tempFolderId = try await ensureTempFolder()
        var results: [DownloadLink] = []
        var trash: [String] = []
        var handedOff = false
        var lastErr: String?

        defer {
            if !handedOff && !trash.isEmpty {
                let toClean = trash
                Task { [weak self] in await self?.cleanupStored(ids: toClean) }
            }
        }

        for f in files {
            do {
                guard let storedId = try await restoreShareFile(shareRef: shareRef, passCodeToken: pct, file: f, parentId: tempFolderId),
                      !storedId.isEmpty else {
                    lastErr = "「\(f.name)」转存后未返回文件 ID"
                    continue
                }
                trash.append(storedId)
                let detail = try await fetchFileDetail(fid: storedId)
                guard let url = extractDownloadUrl(detail), !url.isEmpty else {
                    lastErr = "「\(f.name)」未返回直链"
                    continue
                }
                results.append(DownloadLink(
                    fid: f.fid,
                    downloadUrl: url,
                    name: f.name,
                    size: f.size > 0 ? f.size : PanJson.asInt64(PanJson.get(detail, "size")),
                    md5: f.md5 ?? PanJson.asString(PanJson.get(detail, "hash")),
                    sha1: f.sha1,
                    sha256: f.sha256,
                    storedId: storedId
                ))
                handedOff = true
            } catch {
                lastErr = "「\(f.name)」取直链失败：\(error.localizedDescription)"
            }
        }

        if results.isEmpty, let lastErr {
            throw PanApiError(lastErr)
        }
        return results
    }

    public func getOwnDownloadLinks(files: [PanFileEntry]) async throws -> [DownloadLink] {
        guard !files.isEmpty else { return [] }
        var results: [DownloadLink] = []
        for f in files {
            let detail = try await fetchFileDetail(fid: f.fid)
            guard let url = extractDownloadUrl(detail), !url.isEmpty else { continue }
            results.append(DownloadLink(
                fid: f.fid,
                downloadUrl: url,
                name: f.name,
                size: f.size,
                md5: f.md5 ?? PanJson.asString(PanJson.get(detail, "hash")),
                sha1: f.sha1,
                sha256: f.sha256
            ))
        }
        return results
    }

    public func listOwnDir(parentId: String) async throws -> [PanFileEntry] {
        guard !panToken.isEmpty else { throw PanApiError("迅雷云盘未登录：缺少 pan_token。") }
        var result: [PanFileEntry] = []
        var offset: Int64 = 0
        var pageToken = ""
        let parent = (parentId.isEmpty || parentId == "0") ? "" : parentId

        for page in 0..<200 {
            var q = fileQuery()
            q["parent_id"] = parent
            q["limit"] = "\(XunleiConstants.pageSize)"
            q["with_audit"] = "true"
            q["filters"] = XunleiConstants.notTrashedFilter
            if !pageToken.isEmpty {
                q["page_token"] = pageToken
            } else {
                q["offset"] = "\(offset)"
            }
            let res = try await getJson(url: apiBase + XunleiConstants.filesPath, query: q)
            guard let files = PanJson.asArray(PanJson.get(res, "files")) ?? PanJson.asArray(PanJson.get(res, "list")) else {
                if page == 0 {
                    throw PanApiError("迅雷云盘列目录失败：\(PanJson.asString(PanJson.get(res, "error_description")) ?? "未返回文件列表")")
                }
                break
            }
            for it in files { result.append(normalizeEntry(it)) }
            let next = PanJson.asString(PanJson.get(res, "next_page_token")) ?? ""
            if !next.isEmpty {
                pageToken = next
                continue
            }
            if files.count < XunleiConstants.pageSize { break }
            pageToken = ""
            offset += Int64(files.count)
        }
        return result
    }

    public func deleteFiles(ids: [String]) async throws {
        guard !ids.isEmpty else { return }
        _ = try await postJson(path: XunleiConstants.batchDeletePath, body: ["ids": ids, "space": ""])
    }

    public func cleanupStored(ids: [String]) async {
        do {
            try await deleteFiles(ids: ids)
        } catch {
            lock.withLock { _lastError = "清理转存临时文件失败：\(error.localizedDescription)" }
        }
    }

    // MARK: - Helpers

    private func ensureTempFolder() async throws -> String {
        if let existing = await findRootFolder(name: XunleiConstants.tempFolderName) { return existing }
        let res = try await postJson(
            path: XunleiConstants.filesPath,
            body: ["name": XunleiConstants.tempFolderName, "parent_id": "", "kind": "drive#folder"]
        )
        let node = PanJson.get(res, "file") ?? res
        guard let id = PanJson.asString(PanJson.get(node, "id")), !id.isEmpty else {
            throw PanApiError("迅雷云盘：创建临时转存目录失败")
        }
        return id
    }

    private func findRootFolder(name: String) async -> String? {
        var q = fileQuery()
        q["parent_id"] = ""
        q["limit"] = "100"
        q["filters"] = XunleiConstants.notTrashedFilter
        guard let res = try? await getJson(url: apiBase + XunleiConstants.filesPath, query: q) else { return nil }
        for it in PanJson.asArray(PanJson.get(res, "files")) ?? [] {
            let n = PanJson.asString(PanJson.get(it, "name")) ?? ""
            let k = (PanJson.asString(PanJson.get(it, "kind")) ?? "").lowercased()
            if n == name && k.contains("folder") {
                return PanJson.asString(PanJson.get(it, "id"))
            }
        }
        return nil
    }

    private func restoreShareFile(
        shareRef: PanShareRef,
        passCodeToken: String,
        file: PanFileEntry,
        parentId: String
    ) async throws -> String? {
        let body: [String: Any] = [
            "share_id": shareRef.shareId,
            "pass_code": shareRef.passcode,
            "pass_code_token": passCodeToken,
            "parent_id": parentId,
            "ancestor_ids": [String](),
            "file_ids": [file.fid],
            "specify_parent_id": true,
        ]
        let res = try await postJson(path: XunleiConstants.shareRestorePath, body: body)
        if let traceStr = PanJson.asString(PanJson.getPath(res, "params", "trace_file_ids")),
           let traceObj = PanJson.deserialize(traceStr),
           let mapped = PanJson.asString(PanJson.get(traceObj, file.fid)), !mapped.isEmpty {
            return mapped
        }
        for key in ["recycle_files", "restore_files", "files"] {
            if let arr = PanJson.asArray(PanJson.get(res, key)), let first = arr.first,
               let id = PanJson.asString(PanJson.get(first, "id")), !id.isEmpty {
                return id
            }
        }
        return PanJson.asString(PanJson.get(res, "file_id"))
    }

    private func fetchFileDetail(fid: String) async throws -> Any? {
        let escaped = fid.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? fid
        let url = apiBase + "/drive/v1/files/\(escaped)"
        let res = try await getJson(url: url, query: fileDetailQuery())
        if let u = extractDownloadUrl(res), !u.isEmpty { return res }
        return try await getJson(url: url, query: fileQuery())
    }

    private func extractDownloadUrl(_ res: Any?) -> String? {
        if let direct = PanJson.asString(PanJson.get(res, "web_content_link")), !direct.isEmpty { return direct }
        if let octet = PanJson.asString(PanJson.getPath(res, "links", "application/octet-stream", "url")), !octet.isEmpty {
            return octet
        }
        if let medias = PanJson.asArray(PanJson.get(res, "medias")) {
            for m in medias {
                if let u = PanJson.asString(PanJson.getPath(m, "link", "url")), !u.isEmpty { return u }
            }
        }
        return PanJson.asString(PanJson.get(res, "download_url"))
    }

    private func fileQuery() -> [String: String] {
        [
            XunleiConstants.deviceIdParam: currentDeviceId,
            XunleiConstants.clientIdParam: resolveClientId(),
        ]
    }

    private func fileDetailQuery() -> [String: String] {
        var q = fileQuery()
        q["_magic"] = "2021"
        q["usage"] = "PLAY"
        q["thumbnail_size"] = "SIZE_LARGE"
        q["with"] = #"["hdr10","subtitle_files","task","public_share_tag"]"#
        return q
    }

    // MARK: - HTTP + Captcha Retry

    private struct SendOutcome {
        let payload: Any?
        let needsCaptcha: Bool
        let errorText: String
    }

    private func getJson(url: String, query: [String: String]) async throws -> Any? {
        try await sendWithCaptcha(url: url, query: query, method: "GET", jsonBody: nil)
    }

    private func postJson(path: String, body: [String: Any]) async throws -> Any? {
        try await sendWithCaptcha(url: apiBase + path, query: nil, method: "POST", jsonBody: PanJson.serializeData(body))
    }

    private func sendWithCaptcha(url: String, query: [String: String]?, method: String, jsonBody: Data?) async throws -> Any? {
        var q = query
        func syncDevice() {
            let dev = currentDeviceId
            if !dev.isEmpty, q?[XunleiConstants.deviceIdParam] != nil {
                q?[XunleiConstants.deviceIdParam] = dev
            }
        }
        syncDevice()

        if currentDeviceId.isEmpty, let refresher = captchaRefresher {
            let got0 = await refresher(resolveClientId())
            lock.withLock {
                if let d = got0.deviceId, !d.isEmpty { _deviceId = d }
                if let c = got0.captcha, !c.isEmpty { _captchaToken = c }
            }
            syncDevice()
        }

        let firstUrl = NetworkProxyOptions.buildURL(base: url, query: q, omitEmpty: true)
        let first = try await sendOnce(fullUrl: firstUrl, method: method, jsonBody: jsonBody)
        if !first.needsCaptcha { return first.payload }

        let action = "\(method):\(urlPathOf(url))"
        let isApp = (resolveClientId() == XunleiConstants.appClientId)
        var fresh: String? = nil
        var altDevice: String? = nil

        if isApp {
            fresh = await initAppCaptcha(action: action)
        }
        if (fresh == nil || fresh!.isEmpty), let refresher = captchaRefresher {
            let got = await refresher(resolveClientId())
            if let cap = got.captcha, !cap.isEmpty {
                fresh = cap
                if let d = got.deviceId, !d.isEmpty {
                    lock.withLock { _deviceId = d }
                    syncDevice()
                }
                altDevice = got.altDeviceId
            }
        }
        if (fresh == nil || fresh!.isEmpty) && !isApp {
            fresh = await initAppCaptcha(action: action)
        }

        guard let token = fresh, !token.isEmpty else {
            let why = lock.withLock { _lastCaptchaError }
            throw PanApiError("迅雷云盘要求验证码，但自动申请 captcha_token 失败\(why.isEmpty ? "" : "（\(why)）")")
        }

        lock.withLock { _captchaToken = token }
        let secondUrl = NetworkProxyOptions.buildURL(base: url, query: q, omitEmpty: true)
        let second = try await sendOnce(fullUrl: secondUrl, method: method, jsonBody: jsonBody)
        if !second.needsCaptcha { return second.payload }

        if let alt = altDevice, !alt.isEmpty, alt != currentDeviceId {
            lock.withLock { _deviceId = alt }
            syncDevice()
            let thirdUrl = NetworkProxyOptions.buildURL(base: url, query: q, omitEmpty: true)
            let third = try await sendOnce(fullUrl: thirdUrl, method: method, jsonBody: jsonBody)
            if !third.needsCaptcha { return third.payload }
        }
        throw PanApiError("迅雷云盘验证码刷新后仍失败：\(PanJson.truncate(second.errorText, max: 200))")
    }

    private func sendOnce(fullUrl: String, method: String, jsonBody: Data?) async throws -> SendOutcome {
        guard let url = URL(string: fullUrl) else { throw PanApiError("无效 URL") }
        var req = URLRequest(url: url, timeoutInterval: 60)
        req.httpMethod = method
        if let jsonBody {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = jsonBody
        }
        req.setValue(XunleiConstants.apiUa, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        req.setValue(XunleiConstants.referer, forHTTPHeaderField: "Referer")
        req.setValue(XunleiConstants.origin, forHTTPHeaderField: "Origin")
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        req.setValue("empty", forHTTPHeaderField: "Sec-Fetch-Dest")
        req.setValue("cors", forHTTPHeaderField: "Sec-Fetch-Mode")
        req.setValue("same-site", forHTTPHeaderField: "Sec-Fetch-Site")
        req.setValue(XunleiConstants.clientVersion, forHTTPHeaderField: "X-Client-Version")

        let (dev, cap) = lock.withLock { (_deviceId, _captchaToken) }
        if !dev.isEmpty { req.setValue(dev, forHTTPHeaderField: "X-Device-Id") }
        if !panToken.isEmpty { req.setValue("Bearer \(panToken)", forHTTPHeaderField: XunleiConstants.authorizationHeader) }
        if !cap.isEmpty { req.setValue(cap, forHTTPHeaderField: XunleiConstants.captchaTokenHeader) }

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw PanApiError("无效 HTTP 响应") }
        let text = String(data: data, encoding: .utf8) ?? ""
        let obj = PanJson.deserialize(text)
        let err = PanJson.asString(PanJson.get(obj, "error")) ?? ""
        if err == "captcha_required" || err == "captcha_invalid" {
            return SendOutcome(payload: nil, needsCaptcha: true, errorText: text)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw PanApiError("迅雷云盘接口返回 HTTP \(http.statusCode)：\(PanJson.truncate(text, max: 200))", httpStatus: http.statusCode)
        }
        guard let obj else {
            throw PanApiError("迅雷云盘接口返回无法解析：\(PanJson.truncate(text, max: 200))")
        }
        return SendOutcome(payload: obj, needsCaptcha: false, errorText: "")
    }

    private func initAppCaptcha(action: String) async -> String? {
        let dev = currentDeviceId.isEmpty ? XunleiProtocol.newIdentifier() : currentDeviceId
        let ts = XunleiProtocol.nowTimestamp()
        let body: [String: Any] = [
            "client_id": XunleiConstants.appClientId,
            "action": action,
            "device_id": dev,
            "redirect_uri": "xlaccsdk01://xunlei.com/callback?state=harbor",
            "meta": [
                "client_version": XunleiConstants.appVersion,
                "package_name": XunleiConstants.appPackageName,
                "timestamp": ts,
                "captcha_sign": XunleiProtocol.captchaSign(deviceId: dev, timestamp: ts),
                "user_id": resolveUserId(),
            ],
            "captcha_token": currentCaptchaToken,
        ]
        guard let url = URL(string: authBase + "/v1/shield/captcha/init") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue(XunleiConstants.appUa, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Accept")
        req.setValue(XunleiConstants.appClientId, forHTTPHeaderField: "X-Client-Id")
        req.setValue(dev, forHTTPHeaderField: "X-Device-Id")
        req.setValue(XunleiConstants.appVersion, forHTTPHeaderField: "X-Client-Version")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = PanJson.serializeData(body)

        do {
            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let obj = PanJson.deserialize(data)
            guard (200..<300).contains(code),
                  let token = PanJson.asString(PanJson.get(obj, "captcha_token")), !token.isEmpty else {
                let reason = PanJson.asString(PanJson.get(obj, "error_description"))
                    ?? PanJson.asString(PanJson.get(obj, "error")) ?? "HTTP \(code)"
                lock.withLock { _lastCaptchaError = reason }
                return nil
            }
            return token
        } catch {
            lock.withLock { _lastCaptchaError = error.localizedDescription }
            return nil
        }
    }

    public func resolveClientId() -> String {
        lock.withLock {
            if !_clientId.isEmpty { return _clientId }
            if let payload = Self.decodeJwtPayload(panToken) {
                if let aud = PanJson.asString(PanJson.get(payload, "aud")), !aud.isEmpty {
                    _clientId = aud
                    return aud
                }
                if let arr = PanJson.asArray(PanJson.get(payload, "aud")), let first = arr.first,
                   let aud = PanJson.asString(first), !aud.isEmpty {
                    _clientId = aud
                    return aud
                }
            }
            _clientId = XunleiConstants.clientId
            return _clientId
        }
    }

    private func resolveUserId() -> String {
        lock.withLock {
            if !_userId.isEmpty { return _userId }
            if let payload = Self.decodeJwtPayload(panToken) {
                _userId = PanJson.asString(PanJson.get(payload, "sub"))
                    ?? PanJson.asString(PanJson.get(payload, "user_id")) ?? ""
            }
            return _userId
        }
    }

    public static func decodeJwtPayload(_ token: String) -> Any? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var b64 = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = b64.count % 4
        if rem == 2 { b64 += "==" }
        else if rem == 3 { b64 += "=" }
        guard let data = Data(base64Encoded: b64) else { return nil }
        return PanJson.deserialize(data)
    }

    private func urlPathOf(_ url: String) -> String {
        URL(string: url)?.path ?? "/"
    }

    private func normalizeEntry(_ it: Any) -> PanFileEntry {
        let kind = (PanJson.asString(PanJson.get(it, "kind")) ?? "").lowercased()
        let fid = PanJson.asString(PanJson.get(it, "id")) ?? PanJson.asString(PanJson.get(it, "file_id")) ?? ""
        return PanFileEntry(
            fid: fid,
            name: PanJson.asString(PanJson.get(it, "name")) ?? "",
            size: PanJson.asInt64(PanJson.get(it, "size")),
            isDir: kind == "drive#folder" || kind == "folder",
            token: fid,
            md5: PanJson.asString(PanJson.get(it, "hash"))
        )
    }
}
