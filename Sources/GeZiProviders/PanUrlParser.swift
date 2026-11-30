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

/// Multi-cloud share URL & text parser (Quark / UC / Aliyun / Xunlei).
/// Rejects spoofed domains (e.g. `quark.cn.evil.com`) and avoids false-positive passcodes
/// inside share IDs (e.g. `/s/pwd1234`).
public enum PanUrlParser {
    private static let quarkHost = try! NSRegularExpression(pattern: #"^(?:(?:pan|drive|m|www)\.)?quark\.cn$"#, options: .caseInsensitive)
    private static let ucHost = try! NSRegularExpression(pattern: #"^(?:(?:drive|pan|pc-api|m|www)\.)?uc\.cn$"#, options: .caseInsensitive)
    private static let aliyunHost = try! NSRegularExpression(pattern: #"^(?:(?:www|pan|m)\.)?(?:aliyundrive\.com|alipan\.com)$"#, options: .caseInsensitive)
    private static let xunleiHost = try! NSRegularExpression(pattern: #"^(?:(?:pan|m|www)\.)?xunlei\.com$"#, options: .caseInsensitive)

    private static let shareIdRegex = try! NSRegularExpression(pattern: #"/s/([A-Za-z0-9_-]{4,64})"#, options: [])
    private static let startFidRegex = try! NSRegularExpression(pattern: #"/s/[A-Za-z0-9_-]{4,64}/(?:folder/)?([A-Za-z0-9_-]{4,64})"#, options: [])
    private static let passcodeQueryRegex = try! NSRegularExpression(pattern: #"[?&](?:pwd|password|passcode|code)=([A-Za-z0-9]{1,16})"#, options: .caseInsensitive)
    private static let passcodeCnRegex = try! NSRegularExpression(
        pattern: #"(?<![/A-Za-z0-9])(?:提取码|提取碼|密码|密碼|访问码|訪問碼|分享码|口令)\s*[=:：]?\s*([A-Za-z0-9]{1,16})"#,
        options: []
    )
    private static let httpUrlRegex = try! NSRegularExpression(pattern: #"https?://[^\s"'<>，。；、）】]+"#, options: .caseInsensitive)
    private static let bareUrlRegex = try! NSRegularExpression(
        pattern: #"(?:[\w-]+\.)*(?:quark\.cn|uc\.cn|aliyundrive\.com|alipan\.com|xunlei\.com)/[^\s"'<>，。；、）】]+"#,
        options: .caseInsensitive
    )

    public static func parse(_ text: String) -> PanShareRef? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let urlStr = extractFirstUrl(trimmed),
              let url = URL(string: urlStr),
              let host = url.host,
              let kind = detectKind(host: host) else {
            return nil
        }

        let absStr = url.absoluteString
        guard let shareId = firstCapture(regex: shareIdRegex, in: absStr) else {
            return nil
        }

        let startFid = firstCapture(regex: startFidRegex, in: absStr) ?? "0"
        var passcode = ""
        if let query = url.query, !query.isEmpty,
           let qPwd = firstCapture(regex: passcodeQueryRegex, in: "?" + query) {
            passcode = qPwd
        } else if let cnPwd = firstCapture(regex: passcodeCnRegex, in: trimmed) {
            passcode = cnPwd
        }

        return PanShareRef(
            kind: kind,
            shareId: shareId,
            passcode: passcode,
            startFid: startFid,
            rawUrl: text
        )
    }

    public static func detectKind(host: String) -> PanKind? {
        guard !host.isEmpty else { return nil }
        if matches(quarkHost, host) { return .quark }
        if matches(ucHost, host) { return .uc }
        if matches(aliyunHost, host) { return .aliyun }
        if matches(xunleiHost, host) { return .xunlei }
        return nil
    }

    private static func extractFirstUrl(_ text: String) -> String? {
        let trimSet = CharacterSet(charactersIn: ".,;)]}")
        if let hit = firstMatch(regex: httpUrlRegex, in: text) {
            return hit.trimmingCharacters(in: trimSet)
        }
        if let bare = firstMatch(regex: bareUrlRegex, in: text) {
            return "https://" + bare.trimmingCharacters(in: trimSet)
        }
        return nil
    }

    private static func matches(_ regex: NSRegularExpression, _ str: String) -> Bool {
        let ns = str as NSString
        return regex.firstMatch(in: str, range: NSRange(location: 0, length: ns.length)) != nil
    }

    private static func firstMatch(regex: NSRegularExpression, in str: String) -> String? {
        let ns = str as NSString
        guard let m = regex.firstMatch(in: str, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return ns.substring(with: m.range)
    }

    private static func firstCapture(regex: NSRegularExpression, in str: String) -> String? {
        let ns = str as NSString
        guard let m = regex.firstMatch(in: str, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1 else { return nil }
        let r = m.range(at: 1)
        guard r.location != NSNotFound else { return nil }
        return ns.substring(with: r)
    }
}

/// Result of resolving a Chinese share passcode / kouling into a concrete share URL.
public struct ShareCommandResult: Equatable, Sendable {
    public var success: Bool
    public var url: String
    public var shareId: String
    public var passcode: String
    public var kind: PanKind?
    public var reason: String
    public var source: String

    public init(
        success: Bool,
        url: String = "",
        shareId: String = "",
        passcode: String = "",
        kind: PanKind? = nil,
        reason: String = "",
        source: String = ""
    ) {
        self.success = success
        self.url = url
        self.shareId = shareId
        self.passcode = passcode
        self.kind = kind
        self.reason = reason
        self.source = source
    }

    public static func fail(_ reason: String) -> ShareCommandResult {
        ShareCommandResult(success: false, reason: reason)
    }
}

/// Resolves share commands/kouling (Xunlei official jump API + StarSea for Quark/UC).
/// Never logs raw command text to protect user privacy.
public enum ShareCommandResolver {
    public static let maxCommandLength = 120

    private static let starSeaBase = "https://starsea-api.qwq.pics"
    private static let starSeaResolvePath = "/api/resolve"
    private static let starSeaApiKey = "8bfbe163c670ae500aca5f3b2f060ecc8463e1eb1691ba8d"

    private static let xunleiJumpApi = "https://api-shoulei-ssl.xunlei.com/xlppc.searcher.api/jump"
    private static let xunleiOrigin = "https://sl-m-ssl.xunlei.com"
    private static let xunleiUa =
        "Mozilla/5.0 (Windows NT 10.0; WOW64) AppleWebKit/537.36 (KHTML, like Gecko) " +
        "Chrome/108.0.5359.215 Safari/537.36 TBC/1.3.3.999 Thunder/12.4.4.3740"

    private static let decorations = CharacterSet(charactersIn:
        "「」『』【】《》〈〉“”‘’\"'`()（）[]{}<>.,。，;；:：!！?？、|"
    )

    private static let commandKeywords = try! NSRegularExpression(
        pattern: #"提取码|提取碼|访问码|訪問碼|分享码|口令|密码|密碼|链接|連結|pan\.|quark|uc\.cn|aliyundrive|alipan|xunlei|夸克|阿里|阿里云|迅雷|UC"#,
        options: .caseInsensitive
    )

    private static let quarkKoulingShape = try! NSRegularExpression(
        pattern: #"^/~([A-Za-z0-9]{4,32})~:?/?$"#,
        options: []
    )

    private static let xunleiShareIdRegex = try! NSRegularExpression(
        pattern: #"https?://pan\.xunlei\.com/s/([A-Za-z0-9_-]+)"#,
        options: []
    )

    private static let xunleiPwdRegex = try! NSRegularExpression(
        pattern: #"[?&]pwd=([A-Za-z0-9]+)"#,
        options: []
    )

    public static func normalize(_ text: String) -> String {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        t = t.trimmingCharacters(in: decorations)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func looksLikeChineseCommand(_ text: String) -> Bool {
        let t = normalize(text)
        guard !t.isEmpty, t.count <= 64 else { return false }
        var hasCjk = false
        for scalar in t.unicodeScalars {
            let v = scalar.value
            let isCjk = (v >= 0x4E00 && v <= 0x9FFF) || (v >= 0x3400 && v <= 0x4DBF)
            let isAlnum = (v >= 0x30 && v <= 0x39) || (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A)
            if !isCjk && !isAlnum { return false }
            if isCjk { hasCjk = true }
        }
        return hasCjk
    }

    public static func looksLikeCommand(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count <= maxCommandLength else { return false }
        let lower = t.lowercased()
        if lower.contains("http://") || lower.contains("https://") { return false }

        if looksLikeChineseCommand(t) { return true }
        let ns = t as NSString
        let full = NSRange(location: 0, length: ns.length)
        if quarkKoulingShape.firstMatch(in: t, range: full) != nil { return true }
        if commandKeywords.firstMatch(in: t, range: full) != nil { return true }

        if t.count >= 6 && t.count <= 40 {
            let allAlnum = t.unicodeScalars.allSatisfy { s in
                let v = s.value
                return (v >= 0x30 && v <= 0x39) || (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A)
            }
            if allAlnum { return true }
        }
        return false
    }

    public static func resolve(_ text: String) async -> ShareCommandResult {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return .fail("口令是空的") }
        guard raw.count <= maxCommandLength else { return .fail("这段话太长了，不像口令") }

        var last: ShareCommandResult?
        let isCn = looksLikeChineseCommand(raw)

        if isCn {
            let xl = await resolveXunlei(raw)
            if xl.success { return xl }
            last = xl
        }

        let star = await resolveStarSea(raw)
        if star.success { return star }
        if !star.reason.isEmpty { last = star }

        if !isCn {
            let xl = await resolveXunlei(raw)
            if xl.success { return xl }
            if !xl.reason.isEmpty { last = xl }
        }

        return last ?? .fail("这条口令没能解析出分享链接。")
    }

    private static func resolveXunlei(_ text: String) async -> ShareCommandResult {
        let keyword = normalize(text)
        guard !keyword.isEmpty else { return .fail("口令是空的") }

        let escaped = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? keyword
        let urlStr = "\(xunleiJumpApi)?noredirect=1&t=20&wd=\(escaped)&tn=15007414_5_dg&src=lm&ls=sm3016480&lm_extend=ctype:31"
        guard let url = URL(string: urlStr) else { return .fail("迅雷口令 URL 构造失败") }

        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue(xunleiUa, forHTTPHeaderField: "User-Agent")
        req.setValue(xunleiOrigin + "/", forHTTPHeaderField: "Referer")
        req.setValue(xunleiOrigin, forHTTPHeaderField: "Origin")

        let cfg = NetworkProxyOptions.makeSessionConfiguration(timeout: 20)
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }

        do {
            let (data, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return .fail("迅雷口令解析失败（HTTP \(http.statusCode)）")
            }
            let root = PanJson.deserialize(data)
            let ext = PanJson.get(root, "ext")
            let koulingType = PanJson.asString(PanJson.get(ext, "kouling_type")) ?? ""
            if !koulingType.isEmpty && koulingType.lowercased() != "share_page" {
                return .fail("这条口令不是网盘分享口令")
            }
            let location = PanJson.asString(PanJson.get(root, "location"))
                ?? PanJson.asString(PanJson.get(root, "url")) ?? ""
            guard !location.isEmpty else {
                return .fail("这条迅雷口令没有对应的网盘分享")
            }
            let ns = location as NSString
            guard let idM = xunleiShareIdRegex.firstMatch(in: location, range: NSRange(location: 0, length: ns.length)),
                  idM.numberOfRanges > 1 else {
                return .fail("这条迅雷口令没有对应的网盘分享")
            }
            let shareId = ns.substring(with: idM.range(at: 1))
            var pwd = ""
            if let pwdM = xunleiPwdRegex.firstMatch(in: location, range: NSRange(location: 0, length: ns.length)),
               pwdM.numberOfRanges > 1 {
                pwd = ns.substring(with: pwdM.range(at: 1))
            }
            let shareUrl = pwd.isEmpty ? "https://pan.xunlei.com/s/\(shareId)" : "https://pan.xunlei.com/s/\(shareId)?pwd=\(pwd)"
            return ShareCommandResult(success: true, url: shareUrl, shareId: shareId, passcode: pwd, kind: .xunlei, source: "xunlei")
        } catch {
            return .fail("迅雷口令解析失败（网络异常）")
        }
    }

    private static func resolveStarSea(_ text: String) async -> ShareCommandResult {
        guard let url = URL(string: starSeaBase + starSeaResolvePath) else {
            return .fail("口令解析服务地址无效")
        }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(starSeaApiKey, forHTTPHeaderField: "X-API-Key")
        req.httpBody = PanJson.serializeData([
            "clipboard": text,
            "platform": "auto",
            "step": "parse",
        ])

        let cfg = NetworkProxyOptions.makeSessionConfiguration(timeout: 20)
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }

        do {
            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            switch code {
            case 429: return .fail("口令解析服务限流了，请稍后再试")
            case 401: return .fail("口令解析服务鉴权失败")
            case 413: return .fail("这段话太长了，口令最长 120 字")
            case 400: return .fail("这段文字不是有效的口令")
            case 404: return .fail("口令解析服务暂时不可用")
            case 200..<300: break
            default: return .fail("口令解析失败（HTTP \(code)）")
            }

            let root = PanJson.deserialize(data)
            let ok = PanJson.asBool(PanJson.get(root, "success"))
            let d = PanJson.get(root, "data")
            let pwdId = PanJson.asString(PanJson.get(d, "pwdId")) ?? ""
            let platform = (PanJson.asString(PanJson.get(d, "platform")) ?? "").lowercased()
            let msg = PanJson.asString(PanJson.get(root, "msg")) ?? ""

            guard ok, !pwdId.isEmpty else {
                return .fail(msg.isEmpty ? "口令解析服务没认出这条口令" : msg)
            }
            let kind: PanKind = platform == "uc" ? .uc : .quark
            let host = kind == .uc ? "drive.uc.cn" : "pan.quark.cn"
            return ShareCommandResult(
                success: true,
                url: "https://\(host)/s/\(pwdId)",
                shareId: pwdId,
                passcode: "",
                kind: kind,
                source: "starsea"
            )
        } catch {
            return .fail("口令解析服务没连上")
        }
    }
}
