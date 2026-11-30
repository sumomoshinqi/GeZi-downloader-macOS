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
import CoreImage
import Vision
import AppKit
import GeZiCore

/// Quark QR code login polling stage.
public enum QrLoginStage: Equatable, Sendable {
    case waitingScan
    case scannedWaitConfirm
    case expired
    case gotTicket
}

public struct QrPollResult: Equatable, Sendable {
    public let stage: QrLoginStage
    public let status: Int64
    public let message: String
    public let ticket: String

    public init(stage: QrLoginStage, status: Int64, message: String = "", ticket: String = "") {
        self.stage = stage
        self.status = status
        self.message = message
        self.ticket = ticket
    }
}

public struct QrExchangeResult: Equatable, Sendable {
    public let ok: Bool
    public let cookie: String
    public let nickname: String
    public let error: String

    public init(ok: Bool, cookie: String = "", nickname: String = "", error: String = "") {
        self.ok = ok
        self.cookie = cookie
        self.nickname = nickname
        self.error = error
    }
}

/// Native macOS Quark QR Login Service.
/// On macOS, `URLSession` (Apple TLS 1.3 BoringSSL) passes `pan.quark.cn` ALB TLS checks natively,
/// eliminating the need for bundled OpenSSL DLLs or a Python subprocess bridge.
public final class LoginQrService {
    private let session: URLSession

    public init() {
        let cfg = NetworkProxyOptions.makeSessionConfiguration(timeout: 20, acceptCookies: false)
        self.session = URLSession(configuration: cfg)
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    /// Requests a fresh QR login token and scan URL from Quark `uop.quark.cn`.
    public func getQrCode() async -> (ok: Bool, token: String, qrUrl: String, error: String) {
        let reqId = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let urlStr = "\(QuarkConstants.qrLoginGetToken)?client_id=532&v=1.2&request_id=\(reqId)"
        do {
            let res = try await getJson(urlStr)
            let status = PanJson.asInt64(PanJson.get(res, "status"))
            let token = PanJson.asString(PanJson.getPath(res, "data", "members", "token")) ?? ""
            guard status == 2000000, !token.isEmpty else {
                let msg = PanJson.asString(PanJson.get(res, "message")) ?? "无 token"
                return (false, "", "", "获取扫码登录二维码失败: \(msg)")
            }
            let escaped = token.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? token
            let qrUrl = "\(QuarkConstants.qrLoginScanBase)?token=\(escaped)&client_id=532&ssb=weblogin&uc_param_str=&uc_biz_str=S:custom|OPT:SAREA@0|OPT:IMMERSIVE@1|OPT:BACK_BTN_STYLE@0"
            return (true, token, qrUrl, "")
        } catch {
            return (false, "", "", "扫码登录接口连接失败: \(error.localizedDescription)")
        }
    }

    /// Polls Quark `getServiceTicketByQrcodeToken` every 2 seconds until ticket or expiration.
    public func pollForTicket(
        token: String,
        timeoutSeconds: Int = 180,
        onState: (@Sendable (QrPollResult) -> Void)? = nil
    ) async throws -> QrPollResult {
        let deadline = Date().addingTimeInterval(TimeInterval(timeoutSeconds))
        var lastReported: Int64 = .min
        let escaped = token.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? token

        while Date() < deadline {
            try Task.checkCancellation()
            try await Task.sleep(nanoseconds: 2_000_000_000)
            try Task.checkCancellation()

            let urlStr = "\(QuarkConstants.qrLoginGetTicket)?token=\(escaped)&client_id=532&v=1.2"
            guard let res = try? await getJson(urlStr) else { continue }

            let status = PanJson.asInt64(PanJson.get(res, "status"))
            let message = PanJson.asString(PanJson.get(res, "message")) ?? ""
            let ticket = PanJson.asString(PanJson.getPath(res, "data", "members", "service_ticket")) ?? ""

            if !ticket.isEmpty {
                let r = QrPollResult(stage: .gotTicket, status: status, message: message, ticket: ticket)
                onState?(r)
                return r
            }
            if status == QuarkConstants.qrStatusTokenNotFound || status == QuarkConstants.qrStatusTokenExpired {
                let r = QrPollResult(stage: .expired, status: status, message: message)
                onState?(r)
                return r
            }

            let stage: QrLoginStage = (status == QuarkConstants.qrStatusWaitingScan) ? .waitingScan : .scannedWaitConfirm
            if status != lastReported {
                lastReported = status
                onState?(QrPollResult(stage: stage, status: status, message: message))
            }
        }
        return QrPollResult(stage: .expired, status: -1, message: "超时")
    }

    /// Exchanges `service_ticket` natively against `pan.quark.cn/account/info?st=...&lw=scan`
    /// and enriches cookies (`__pus`, `__puus`) across `drive-pc.quark.cn` / `drive.quark.cn`.
    public func exchangeTicket(_ ticket: String) async -> QrExchangeResult {
        guard !ticket.isEmpty else {
            return QrExchangeResult(ok: false, error: "service_ticket 为空")
        }

        var jar: [String: String] = [:]
        var problems: [String] = []
        var nickname = ""
        let stQ = ticket.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ticket

        // 1) Primary entry: pan.quark.cn/account/info?st=...&lw=scan (issues __pus + nickname)
        let primaryUrl = "\(QuarkConstants.accountUrl)?st=\(stQ)&lw=scan"
        do {
            let (status, body) = try await fetchAndMergeCookies(
                urlStr: primaryUrl,
                extraHeaders: [
                    "Origin": "https://pan.quark.cn",
                    "Accept": "text/html,application/xhtml+xml,application/json,*/*;q=0.8",
                ],
                jar: &jar
            )
            if status == 200, let json = PanJson.deserialize(body) {
                if let nick = PanJson.asString(PanJson.getPath(json, "data", "nickname")), !nick.isEmpty {
                    nickname = nick
                }
            } else if status != 200 {
                problems.append("account/info HTTP \(status)")
            }
        } catch {
            problems.append("pan.quark.cn 失败: \(error.localizedDescription)")
        }

        // 2) Enrich session cookies (__puus) via drive-pc & drive endpoints
        let enrichUrls = [
            "https://pan.quark.cn/list",
            "https://drive-pc.quark.cn/1/clouddrive/file/sort?pr=ucpro&fr=pc&uc_param_str=&pdir_fid=0&_page=1&_size=50&_fetch_total=1&_sort=file_type:asc,updated_at:desc",
            "https://drive.quark.cn/1/clouddrive/member?pr=ucpro&fr=pc&uc_param_str=&fetch_subscribe=true",
        ]
        let driveUa = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/124.0 Safari/537.36"
        for u in enrichUrls {
            do {
                _ = try await fetchAndMergeCookies(
                    urlStr: u,
                    extraHeaders: [
                        "User-Agent": driveUa,
                        "Origin": "https://pan.quark.cn",
                    ],
                    jar: &jar
                )
            } catch {
                problems.append("\(URL(string: u)?.host ?? u) 失败")
            }
        }

        let cookieStr = CookieText.join(jar)
        let lowerKeys = Set(jar.keys.map { $0.lowercased() })
        if lowerKeys.contains("__pus") || lowerKeys.contains("__puus") {
            return QrExchangeResult(ok: true, cookie: cookieStr, nickname: nickname)
        }
        let detail = problems.isEmpty ? "" : "（\(problems.joined(separator: " | "))）"
        return QrExchangeResult(ok: false, cookie: cookieStr, error: "扫码登录未能取回关键登录态(__pus/__puus)\(detail)")
    }

    private func getJson(_ urlStr: String) async throws -> Any? {
        guard let url = URL(string: urlStr) else { throw PanApiError("无效 URL") }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue(QuarkConstants.apiUa, forHTTPHeaderField: "User-Agent")
        req.setValue(QuarkConstants.referer, forHTTPHeaderField: "Referer")
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
        let (data, _) = try await session.data(for: req)
        return PanJson.deserialize(data)
    }

    private func fetchAndMergeCookies(
        urlStr: String,
        extraHeaders: [String: String],
        jar: inout [String: String]
    ) async throws -> (Int, String) {
        guard let url = URL(string: urlStr) else { throw PanApiError("无效 URL") }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue(QuarkConstants.dlUa, forHTTPHeaderField: "User-Agent")
        req.setValue(QuarkConstants.referer, forHTTPHeaderField: "Referer")
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
        for (k, v) in extraHeaders {
            req.setValue(v, forHTTPHeaderField: k)
        }
        if !jar.isEmpty {
            req.setValue(CookieText.join(jar), forHTTPHeaderField: "Cookie")
        }

        let (data, resp) = try await session.data(for: req)
        let http = resp as? HTTPURLResponse
        if let http {
            for (k, v) in ResponseCookieExtractor.extract(from: http, url: url) where !k.isEmpty && !v.isEmpty {
                jar[k] = v
            }
        }
        return (http?.statusCode ?? -1, String(data: data, encoding: .utf8) ?? "")
    }
}

/// Native macOS QR Code Encoder (CoreImage) and Decoder (Vision framework).
/// Replaces ZXing.Net with zero third-party dependencies.
public enum QrImageTool {
    /// Generates a crisp QR code `NSImage` for the given payload text.
    public static func generateImage(from text: String, size: CGFloat = 240) -> NSImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator"),
              let data = text.data(using: .utf8) else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }

        let scaleX = size / output.extent.width
        let scaleY = size / output.extent.height
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))

        let context = CIContext()
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: size, height: size))
    }

    /// Decodes QR code string payloads from an `NSImage` using Apple Vision.
    public static func decode(image: NSImage) -> [String] {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return []
        }
        return decode(cgImage: cgImage)
    }

    public static func decode(data: Data) -> [String] {
        guard let img = NSImage(data: data) else { return [] }
        return decode(image: img)
    }

    public static func decode(cgImage: CGImage) -> [String] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
            let observations = request.results ?? []
            return observations.compactMap { $0.payloadStringValue }.filter { !$0.isEmpty }
        } catch {
            return []
        }
    }
}
