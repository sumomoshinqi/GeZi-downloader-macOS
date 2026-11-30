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
import Network
import Security
import GeZiCore

/// Result of preflight probing a download URL (`Range: bytes=0-0` / `HEAD`).
public struct PreflightInfo: Equatable, Sendable {
    public let finalUrl: String
    public let totalBytes: Int64
    public let supportsRange: Bool
    public let validator: String

    public init(finalUrl: String, totalBytes: Int64, supportsRange: Bool, validator: String) {
        self.finalUrl = finalUrl
        self.totalBytes = totalBytes
        self.supportsRange = supportsRange
        self.validator = validator
    }
}

/// Transport-layer error classification so the engine distinguishes retriable interruptions,
/// expired direct links (401/403/410), rate limits (429/503), and range-ignored responses.
public enum RangeTransportError: LocalizedError, Sendable {
    case invalidUrl(String)
    case linkExpired(status: Int)
    case rateLimited(status: Int)
    case httpError(status: Int, message: String)
    case rangeIgnored
    case earlyEOF(received: Int64, expected: Int64)
    case timeout(String)
    case connectionClosed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidUrl(let u): return "无效下载地址: \(u)"
        case .linkExpired(let s): return "直链已失效或无权限（HTTP \(s)）"
        case .rateLimited(let s): return "服务端限流或繁忙（HTTP \(s)）"
        case .httpError(let s, let m): return "HTTP \(s): \(m)"
        case .rangeIgnored: return "服务端忽略了 Range 请求头（返回了 200 全量流）"
        case .earlyEOF(let r, let e): return "连接提前关闭（提前 EOF，已读 \(r)/\(e) 字节）"
        case .timeout(let m): return "连接或读取超时：\(m)"
        case .connectionClosed(let m): return "传输中断：\(m)"
        }
    }

    public var isRetriable: Bool {
        switch self {
        case .rateLimited, .earlyEOF, .timeout, .connectionClosed: return true
        case .httpError(let s, _): return s == 408 || s >= 500
        case .invalidUrl, .linkExpired, .rangeIgnored: return false
        }
    }

    public var needsLinkRefresh: Bool {
        switch self {
        case .linkExpired: return true
        default: return false
        }
    }
}

/// High-concurrency HTTP/1.1 Range transport.
///
/// Uses raw `Network.framework` (`NWConnection`) forcing ALPN `"http/1.1"` when direct mode is active,
/// ensuring every worker receives an independent TCP socket (critical for cloud CDNs that throttle
/// per TCP connection). Automatically falls back to `URLSession` when system proxy is enabled.
public enum HttpRangeTransport {
    private static let nwQueue = DispatchQueue(label: "com.sumomoshinqi.gezi.nw", qos: .userInitiated, attributes: .concurrent)

    /// Probes the URL via `Range: bytes=0-0` to discover exact length, range support, and validator (ETag/Last-Modified).
    public static func preflightProbe(
        url urlString: String,
        headers: [String: String],
        useSystemProxy: Bool = false,
        timeout: TimeInterval = 20
    ) async throws -> PreflightInfo {
        guard let url = URL(string: urlString) else {
            throw RangeTransportError.invalidUrl(urlString)
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.urlCache = nil
        if !useSystemProxy { cfg.connectionProxyDictionary = [:] }
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }

        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "GET"
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        req.setValue("bytes=0-0", forHTTPHeaderField: "Range")

        let (bytes, resp) = try await session.bytes(for: req)
        defer { bytes.task.cancel() }

        guard let http = resp as? HTTPURLResponse else {
            throw RangeTransportError.connectionClosed("无效 HTTP 响应")
        }
        let status = http.statusCode
        if status == 401 || status == 403 || status == 410 {
            throw RangeTransportError.linkExpired(status: status)
        }
        if status == 429 || status == 503 {
            throw RangeTransportError.rateLimited(status: status)
        }
        guard status == 206 || status == 200 else {
            throw RangeTransportError.httpError(status: status, message: HTTPURLResponse.localizedString(forStatusCode: status))
        }

        let finalUrl = http.url?.absoluteString ?? urlString
        let etag = http.value(forHTTPHeaderField: "ETag") ?? ""
        let lastMod = http.value(forHTTPHeaderField: "Last-Modified") ?? ""
        let validator = !etag.isEmpty ? etag : lastMod

        if status == 206, let cr = http.value(forHTTPHeaderField: "Content-Range"),
           let total = parseContentRangeTotal(cr) {
            return PreflightInfo(finalUrl: finalUrl, totalBytes: total, supportsRange: true, validator: validator)
        }

        let contentLen = http.expectedContentLength
        let acceptsRanges = (http.value(forHTTPHeaderField: "Accept-Ranges") ?? "").lowercased().contains("bytes")
        return PreflightInfo(
            finalUrl: finalUrl,
            totalBytes: contentLen > 0 ? contentLen : 0,
            supportsRange: status == 206 || acceptsRanges,
            validator: validator
        )
    }

    private final class DataAccumulator: @unchecked Sendable {
        var data = Data()
        init(capacity: Int) { data.reserveCapacity(capacity) }
    }

    /// Fetches a small byte range into memory (used for MP4 `moov` probing and strict sampling verification).
    public static func fetchRangeData(
        url urlString: String,
        start: Int64,
        end: Int64,
        headers: [String: String],
        useSystemProxy: Bool = false,
        timeout: TimeInterval = 30
    ) async throws -> Data {
        let box = DataAccumulator(capacity: Int(min(end - start + 1, 4 * 1024 * 1024)))
        try await streamRange(
            url: urlString,
            start: start,
            end: end,
            headers: headers,
            useSystemProxy: useSystemProxy,
            timeout: timeout
        ) { chunk in
            box.data.append(chunk)
        }
        return box.data
    }

    /// Streams exact inclusive byte range `[start, end]` invoking `onData` for each network read.
    /// Guarantees strict Early-EOF detection: returns normally ONLY if all `end - start + 1` bytes arrive.
    public static func streamRange(
        url urlString: String,
        start: Int64,
        end: Int64,
        headers: [String: String],
        useSystemProxy: Bool = false,
        timeout: TimeInterval = 25,
        onData: @Sendable (Data) async throws -> Void
    ) async throws {
        if useSystemProxy {
            try await streamRangeViaURLSession(
                url: urlString,
                start: start,
                end: end,
                headers: headers,
                timeout: timeout,
                onData: onData
            )
            return
        }

        try await streamRangeViaNWConnection(
            url: urlString,
            start: start,
            end: end,
            headers: headers,
            timeout: timeout,
            redirectDepth: 0,
            onData: onData
        )
    }

    /// Streams a full non-Range download (fallback when server does not support Range requests).
    public static func streamFull(
        url urlString: String,
        headers: [String: String],
        useSystemProxy: Bool = false,
        timeout: TimeInterval = 60,
        onData: @Sendable (Data) async throws -> Void
    ) async throws -> Int64 {
        guard let url = URL(string: urlString) else {
            throw RangeTransportError.invalidUrl(urlString)
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.urlCache = nil
        if !useSystemProxy { cfg.connectionProxyDictionary = [:] }
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }

        var req = URLRequest(url: url, timeoutInterval: timeout)
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }

        let (bytes, resp) = try await session.bytes(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw RangeTransportError.connectionClosed("无效 HTTP 响应")
        }
        let status = http.statusCode
        if status == 401 || status == 403 || status == 410 { throw RangeTransportError.linkExpired(status: status) }
        if status == 429 || status == 503 { throw RangeTransportError.rateLimited(status: status) }
        guard (200..<300).contains(status) else {
            throw RangeTransportError.httpError(status: status, message: HTTPURLResponse.localizedString(forStatusCode: status))
        }

        var buffer = Data()
        buffer.reserveCapacity(128 * 1024)
        var totalRead: Int64 = 0
        for try await byte in bytes {
            try Task.checkCancellation()
            buffer.append(byte)
            if buffer.count >= 64 * 1024 {
                let chunk = buffer
                buffer.removeAll(keepingCapacity: true)
                totalRead += Int64(chunk.count)
                try await onData(chunk)
            }
        }
        if !buffer.isEmpty {
            totalRead += Int64(buffer.count)
            try await onData(buffer)
        }
        return totalRead
    }

    // MARK: - Raw NWConnection HTTP/1.1 Transport

    private static func streamRangeViaNWConnection(
        url urlString: String,
        start: Int64,
        end: Int64,
        headers: [String: String],
        timeout: TimeInterval,
        redirectDepth: Int,
        onData: @Sendable (Data) async throws -> Void
    ) async throws {
        guard redirectDepth <= 6 else {
            throw RangeTransportError.httpError(status: 310, message: "重定向次数过多")
        }
        guard let url = URL(string: urlString),
              let host = url.host,
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw RangeTransportError.invalidUrl(urlString)
        }

        let isHttps = (scheme == "https")
        let portNum = url.port ?? (isHttps ? 443 : 80)
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(portNum)) else {
            throw RangeTransportError.invalidUrl(urlString)
        }

        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.connectionTimeout = max(5, Int(timeout))
        tcpOptions.noDelay = true

        let params: NWParameters
        if isHttps {
            let tlsOptions = NWProtocolTLS.Options()
            // Force HTTP/1.1 ALPN so every connection gets its own dedicated TCP stream & rate bucket
            sec_protocol_options_add_tls_application_protocol(tlsOptions.securityProtocolOptions, "http/1.1")
            sec_protocol_options_set_tls_server_name(tlsOptions.securityProtocolOptions, host)
            params = NWParameters(tls: tlsOptions, tcp: tcpOptions)
        } else {
            params = NWParameters(tls: nil, tcp: tcpOptions)
        }

        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: params)
        defer { conn.cancel() }

        try await connectNW(conn, timeout: timeout)

        // Construct HTTP/1.1 GET request
        let rawPath = url.path.isEmpty ? "/" : url.path
        let pathAndQuery: String
        if let q = url.query, !q.isEmpty {
            pathAndQuery = "\(rawPath)?\(q)"
        } else {
            pathAndQuery = rawPath
        }
        let hostHeader = url.port != nil ? "\(host):\(portNum)" : host

        var reqStr = "GET \(pathAndQuery) HTTP/1.1\r\n"
        reqStr += "Host: \(hostHeader)\r\n"
        reqStr += "Range: bytes=\(start)-\(end)\r\n"
        reqStr += "Connection: close\r\n"
        reqStr += "Accept-Encoding: identity\r\n"
        for (k, v) in headers {
            let kl = k.lowercased()
            if kl == "host" || kl == "range" || kl == "connection" || kl == "accept-encoding" { continue }
            reqStr += "\(k): \(v)\r\n"
        }
        reqStr += "\r\n"

        try await sendNW(conn, data: Data(reqStr.utf8))

        // Read response headers until "\r\n\r\n"
        let headerDelimiter = Data([13, 10, 13, 10])
        var headerBuf = Data()
        var initialBody = Data()

        while true {
            try Task.checkCancellation()
            let (chunk, isComplete) = try await receiveNW(conn, maxLen: 65536, timeout: timeout)
            if let chunk, !chunk.isEmpty {
                headerBuf.append(chunk)
                if let range = headerBuf.range(of: headerDelimiter) {
                    let rawHeaders = headerBuf.subdata(in: 0..<range.lowerBound)
                    initialBody = headerBuf.subdata(in: range.upperBound..<headerBuf.count)
                    headerBuf = rawHeaders
                    break
                }
                if headerBuf.count > 128 * 1024 {
                    throw RangeTransportError.connectionClosed("HTTP 响应头过大")
                }
            }
            if isComplete {
                throw RangeTransportError.connectionClosed("未收到完整 HTTP 响应头连接即关闭")
            }
        }

        let (status, respHeaders) = parseHttpHeaderBlock(headerBuf)

        // Follow HTTP redirects
        if [301, 302, 303, 307, 308].contains(status),
           let location = respHeaders["location"], !location.isEmpty {
            let nextUrl = URL(string: location, relativeTo: url)?.absoluteString ?? location
            conn.cancel()
            try await streamRangeViaNWConnection(
                url: nextUrl,
                start: start,
                end: end,
                headers: headers,
                timeout: timeout,
                redirectDepth: redirectDepth + 1,
                onData: onData
            )
            return
        }

        if status == 401 || status == 403 || status == 410 {
            throw RangeTransportError.linkExpired(status: status)
        }
        if status == 429 || status == 503 {
            throw RangeTransportError.rateLimited(status: status)
        }
        if status == 200 {
            // Only acceptable if we literally asked for start == 0 and total length matches end + 1
            let cl = Int64(respHeaders["content-length"] ?? "") ?? -1
            if start != 0 || cl != (end - start + 1) {
                throw RangeTransportError.rangeIgnored
            }
        } else if status != 206 {
            throw RangeTransportError.httpError(status: status, message: HTTPURLResponse.localizedString(forStatusCode: status))
        }

        let expectedBytes = end - start + 1
        var received: Int64 = 0

        if !initialBody.isEmpty {
            let take = Int(min(Int64(initialBody.count), expectedBytes))
            if take > 0 {
                let slice = take == initialBody.count ? initialBody : initialBody.prefix(take)
                received += Int64(slice.count)
                try await onData(slice)
            }
        }

        while received < expectedBytes {
            try Task.checkCancellation()
            let (chunk, isComplete) = try await receiveNW(conn, maxLen: 256 * 1024, timeout: timeout)
            if let chunk, !chunk.isEmpty {
                let remaining = expectedBytes - received
                let take = Int(min(Int64(chunk.count), remaining))
                if take > 0 {
                    let slice = take == chunk.count ? chunk : chunk.prefix(take)
                    received += Int64(slice.count)
                    try await onData(slice)
                }
            }
            if received >= expectedBytes {
                break
            }
            if isComplete {
                // Critical v2.4.4 fix: NEVER report early EOF as complete!
                throw RangeTransportError.earlyEOF(received: received, expected: expectedBytes)
            }
        }
    }

    // MARK: - URLSession Proxy Fallback Transport

    private static func streamRangeViaURLSession(
        url urlString: String,
        start: Int64,
        end: Int64,
        headers: [String: String],
        timeout: TimeInterval,
        onData: @Sendable (Data) async throws -> Void
    ) async throws {
        guard let url = URL(string: urlString) else {
            throw RangeTransportError.invalidUrl(urlString)
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.urlCache = nil
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }

        var req = URLRequest(url: url, timeoutInterval: timeout)
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        req.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")

        let (bytes, resp) = try await session.bytes(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw RangeTransportError.connectionClosed("无效响应")
        }
        let status = http.statusCode
        if status == 401 || status == 403 || status == 410 { throw RangeTransportError.linkExpired(status: status) }
        if status == 429 || status == 503 { throw RangeTransportError.rateLimited(status: status) }
        if status == 200 && (start != 0 || http.expectedContentLength != (end - start + 1)) {
            throw RangeTransportError.rangeIgnored
        }
        guard status == 206 || status == 200 else {
            throw RangeTransportError.httpError(status: status, message: HTTPURLResponse.localizedString(forStatusCode: status))
        }

        let expected = end - start + 1
        var received: Int64 = 0
        var buf = Data()
        buf.reserveCapacity(64 * 1024)

        for try await b in bytes {
            try Task.checkCancellation()
            if received + Int64(buf.count) >= expected { break }
            buf.append(b)
            if buf.count >= 64 * 1024 {
                let chunk = buf
                buf.removeAll(keepingCapacity: true)
                received += Int64(chunk.count)
                try await onData(chunk)
            }
        }
        if !buf.isEmpty {
            received += Int64(buf.count)
            try await onData(buf)
        }
        if received < expected {
            throw RangeTransportError.earlyEOF(received: received, expected: expected)
        }
    }

    // MARK: - NWConnection Async Bridges (race-free single-resume)

    private final class OnceBox<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var resumed = false
        private var cont: CheckedContinuation<T, Error>?

        init(_ cont: CheckedContinuation<T, Error>) {
            self.cont = cont
        }

        func resume(returning value: T) {
            lock.lock()
            guard !resumed, let c = cont else { lock.unlock(); return }
            resumed = true
            cont = nil
            lock.unlock()
            c.resume(returning: value)
        }

        func resume(throwing error: Error) {
            lock.lock()
            guard !resumed, let c = cont else { lock.unlock(); return }
            resumed = true
            cont = nil
            lock.unlock()
            c.resume(throwing: error)
        }
    }

    private static func connectNW(_ conn: NWConnection, timeout: TimeInterval) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                let box = OnceBox(cont)
                let timer = DispatchSource.makeTimerSource(queue: nwQueue)
                timer.schedule(deadline: .now() + timeout)
                timer.setEventHandler {
                    conn.cancel()
                    box.resume(throwing: RangeTransportError.timeout("TCP/TLS 连接超时"))
                }
                timer.resume()

                conn.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        timer.cancel()
                        conn.stateUpdateHandler = nil
                        box.resume(returning: ())
                    case .failed(let err):
                        timer.cancel()
                        conn.stateUpdateHandler = nil
                        box.resume(throwing: RangeTransportError.connectionClosed(err.localizedDescription))
                    case .cancelled:
                        timer.cancel()
                        conn.stateUpdateHandler = nil
                        box.resume(throwing: CancellationError())
                    default:
                        break
                    }
                }
                conn.start(queue: nwQueue)
            }
        } onCancel: {
            conn.cancel()
        }
    }

    private static func sendNW(_ conn: NWConnection, data: Data) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let box = OnceBox(cont)
            conn.send(content: data, completion: .contentProcessed { err in
                if let err {
                    box.resume(throwing: RangeTransportError.connectionClosed(err.localizedDescription))
                } else {
                    box.resume(returning: ())
                }
            })
        }
    }

    private static func receiveNW(_ conn: NWConnection, maxLen: Int, timeout: TimeInterval) async throws -> (Data?, Bool) {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<(Data?, Bool), Error>) in
                let box = OnceBox(cont)
                let timer = DispatchSource.makeTimerSource(queue: nwQueue)
                timer.schedule(deadline: .now() + timeout)
                timer.setEventHandler {
                    conn.cancel()
                    box.resume(throwing: RangeTransportError.timeout("读取响应数据超时"))
                }
                timer.resume()

                conn.receive(minimumIncompleteLength: 1, maximumLength: maxLen) { data, _, isComplete, error in
                    timer.cancel()
                    if let error {
                        box.resume(throwing: RangeTransportError.connectionClosed(error.localizedDescription))
                    } else {
                        box.resume(returning: (data, isComplete))
                    }
                }
            }
        } onCancel: {
            conn.cancel()
        }
    }

    // MARK: - HTTP Header Parsing

    private static func parseHttpHeaderBlock(_ raw: Data) -> (Int, [String: String]) {
        let text = String(data: raw, encoding: .isoLatin1) ?? ""
        let lines = text.components(separatedBy: "\r\n")
        guard let first = lines.first else { return (-1, [:]) }
        let parts = first.split(separator: " ", maxSplits: 2)
        let status = parts.count >= 2 ? (Int(parts[1]) ?? -1) : -1
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            let val = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            headers[key] = val
        }
        return (status, headers)
    }

    public static func parseContentRangeTotal(_ contentRange: String) -> Int64? {
        guard let slash = contentRange.lastIndex(of: "/") else { return nil }
        let totalStr = String(contentRange[contentRange.index(after: slash)...]).trimmingCharacters(in: .whitespaces)
        return Int64(totalStr)
    }
}
