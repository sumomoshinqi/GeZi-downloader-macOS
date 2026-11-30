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

/// Shared Quark endpoints and client constants (used by both Providers and DownloadEngine defaults).
public enum QuarkConstants {
    public static let apiBase = "https://drive-pc.quark.cn"
    public static let accountUrl = "https://pan.quark.cn/account/info"
    public static let configUrl = "https://drive-pc.quark.cn/1/clouddrive/config?pr=ucpro&fr=pc"
    public static let referer = "https://pan.quark.cn/"
    public static let origin = "https://pan.quark.cn"

    public static let apiUa =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 " +
        "(KHTML, like Gecko) quark-cloud-drive/3.14.2 Chrome/112.0.5615.165 " +
        "Electron/24.1.3.8 Safari/537.36 Channel/pckk_other_ch"

    public static let dlUa = apiUa

    public static let defaultFolder = "GeZi"
    public static let loginCookieKey = "__puus"
    public static let cookiePus = "__pus"

    public static let qrLoginGetToken = "https://uop.quark.cn/cas/ajax/getTokenForQrcodeLogin"
    public static let qrLoginGetTicket = "https://uop.quark.cn/cas/ajax/getServiceTicketByQrcodeToken"
    public static let qrLoginScanBase = "https://su.quark.cn/4_eMHBJ"
    public static let casLoginUrl = "https://uop.quark.cn/cas/login"

    public static let qrStatusWaitingScan: Int64 = 50004001
    public static let qrStatusTokenNotFound: Int64 = 50004002
    public static let qrStatusTokenExpired: Int64 = 50004003

    public static let downloadThreads = 64
    public static let downloadChunk = 256 * 1024
}

/// Client identity profile per cloud drive so API link-fetching and CDN downloads use identical fingerprints.
public struct PanClientProfile: Sendable {
    public let kind: PanKind
    public let apiUserAgent: String
    public let downloadUserAgent: String
    public let referer: String
    public let origin: String
    public let query: [(String, String)]
    public let commonHeaders: [String: String]
    public let forbiddenHeaders: Set<String>

    private static let quarkProfile: PanClientProfile = {
        let ua = QuarkConstants.apiUa
        return PanClientProfile(
            kind: .quark,
            apiUserAgent: ua,
            downloadUserAgent: ua,
            referer: "https://pan.quark.cn/",
            origin: "https://pan.quark.cn",
            query: [("pr", "ucpro"), ("fr", "pc"), ("sys", "win32"), ("ve", "3.14.2")],
            commonHeaders: common(dest: "empty", mode: "cors", site: "same-site", secChUa: nil),
            forbiddenHeaders: []
        )
    }()

    private static let ucProfile: PanClientProfile = {
        let ua =
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 " +
            "(KHTML, like Gecko) uc-cloud-drive/2.5.20 Chrome/100.0.4896.160 " +
            "Electron/18.3.5.4-b478491100 Safari/537.36 Channel/ucpan_other_ch"
        let secCh = "\"Not=A?Brand\";v=\"99\", \"Chromium\";v=\"100\", \"Google Chrome\";v=\"100\""
        return PanClientProfile(
            kind: .uc,
            apiUserAgent: ua,
            downloadUserAgent: ua,
            referer: "https://drive.uc.cn/",
            origin: "https://drive.uc.cn",
            query: [("pr", "UCBrowser"), ("fr", "pc"), ("sys", "win32"), ("ve", "1.8.8")],
            commonHeaders: common(dest: "empty", mode: "cors", site: "same-site", secChUa: secCh),
            forbiddenHeaders: []
        )
    }()

    private static let aliyunProfile: PanClientProfile = {
        let ua =
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 " +
            "(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
        return PanClientProfile(
            kind: .aliyun,
            apiUserAgent: ua,
            downloadUserAgent: ua,
            referer: "https://www.alipan.com/",
            origin: "https://www.alipan.com",
            query: [],
            commonHeaders: common(dest: "empty", mode: "cors", site: "same-site", secChUa: nil),
            forbiddenHeaders: []
        )
    }()

    private static let xunleiProfile: PanClientProfile = {
        let ua =
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 " +
            "(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
        return PanClientProfile(
            kind: .xunlei,
            apiUserAgent: ua,
            downloadUserAgent: ua,
            referer: "https://pan.xunlei.com/",
            origin: "https://pan.xunlei.com",
            query: [],
            commonHeaders: common(dest: "empty", mode: "cors", site: "same-site", secChUa: nil),
            forbiddenHeaders: ["sec-ch-ua", "sec-ch-ua-mobile", "sec-ch-ua-platform"]
        )
    }()

    private static func common(dest: String, mode: String, site: String, secChUa: String?) -> [String: String] {
        var d: [String: String] = [
            "Accept": "application/json, text/plain, */*",
            "Accept-Language": "zh-CN,zh;q=0.9,en;q=0.8",
            "Cache-Control": "no-cache",
            "Pragma": "no-cache",
            "Sec-Fetch-Dest": dest,
            "Sec-Fetch-Mode": mode,
            "Sec-Fetch-Site": site,
        ]
        if let secChUa, !secChUa.isEmpty {
            d["Sec-Ch-Ua"] = secChUa
        }
        return d
    }

    public static func `for`(_ kind: PanKind) -> PanClientProfile {
        switch kind {
        case .quark: return quarkProfile
        case .uc: return ucProfile
        case .aliyun: return aliyunProfile
        case .xunlei: return xunleiProfile
        }
    }

    public func applyHeaders(to target: inout [String: String]) {
        let existingLower = Set(target.keys.map { $0.lowercased() })
        for (k, v) in commonHeaders {
            let kl = k.lowercased()
            if forbiddenHeaders.contains(kl) { continue }
            if existingLower.contains(kl) { continue }
            target[k] = v
        }
    }

    public func queryDictionary(extra: [(String, String?)] = []) -> [String: String] {
        var d: [String: String] = [:]
        for (k, v) in query {
            d[k] = v
        }
        for (k, v) in extra {
            if let v {
                d[k] = v
            } else {
                d.removeValue(forKey: k)
            }
        }
        return d
    }
}
