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
import Darwin

/// Lightweight deterministic loopback HTTP/1.1 test server bound to `127.0.0.1:0`.
/// Supports Range requests (`206 Partial Content`), early EOF truncation simulation,
/// and request recording for provider contract & download engine tests.
final class MockHttpServer: @unchecked Sendable {
    struct Request: Sendable {
        let method: String
        let target: String // path + query
        let path: String
        let query: String
        let headers: [String: String] // lowercased keys
        let body: Data
    }

    struct Response: Sendable {
        var status: Int = 200
        var reason: String = "OK"
        var headers: [String: String] = [:]
        var body: Data = Data()
        /// Optional declared Content-Length override (used to simulate early EOF truncation!).
        var declaredContentLength: Int? = nil

        static func json(_ object: Any, status: Int = 200, headers: [String: String] = [:]) -> Response {
            let data = (try? JSONSerialization.data(withJSONObject: object, options: [])) ?? Data("{}".utf8)
            var h = headers
            h["Content-Type"] = "application/json; charset=utf-8"
            return Response(status: status, reason: status == 200 ? "OK" : "Error", headers: h, body: data)
        }

        static func text(_ str: String, status: Int = 200, headers: [String: String] = [:]) -> Response {
            var h = headers
            h["Content-Type"] = "text/plain; charset=utf-8"
            return Response(status: status, reason: status == 200 ? "OK" : "Error", headers: h, body: Data(str.utf8))
        }
    }

    private let listenFd: Int32
    public let port: UInt16
    public var baseUrl: String { "http://127.0.0.1:\(port)" }

    private let lock = NSLock()
    private var stopped = false
    private var _requests: [Request] = []
    private let handler: @Sendable (Request) -> Response

    var recordedRequests: [Request] {
        lock.lock()
        defer { lock.unlock() }
        return _requests
    }

    init(handler: @escaping @Sendable (Request) -> Response) throws {
        self.handler = handler
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw NSError(domain: "MockHttpServer", code: Int(errno))
        }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")

        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0 else {
            Darwin.close(fd)
            throw NSError(domain: "MockHttpServer", code: Int(errno))
        }
        guard Darwin.listen(fd, 256) == 0 else {
            Darwin.close(fd)
            throw NSError(domain: "MockHttpServer", code: Int(errno))
        }

        var bound = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &bound) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(fd, $0, &len)
            }
        }

        self.listenFd = fd
        self.port = UInt16(bigEndian: bound.sin_port)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.acceptLoop()
        }
    }

    deinit {
        stop()
    }

    func stop() {
        lock.lock()
        if stopped {
            lock.unlock()
            return
        }
        stopped = true
        lock.unlock()
        Darwin.shutdown(listenFd, SHUT_RDWR)
        Darwin.close(listenFd)
    }

    private func isStopped() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    private func acceptLoop() {
        while !isStopped() {
            var clientAddr = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let clientFd = withUnsafeMutablePointer(to: &clientAddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.accept(listenFd, $0, &len)
                }
            }
            if clientFd < 0 {
                if isStopped() { break }
                continue
            }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.handleClient(fd: clientFd)
            }
        }
    }

    private func handleClient(fd: Int32) {
        defer { Darwin.close(fd) }
        var tv = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        guard let req = readRequest(fd: fd) else { return }
        lock.lock()
        _requests.append(req)
        lock.unlock()

        let resp = handler(req)
        writeResponse(fd: fd, resp: resp)
    }

    private func readRequest(fd: Int32) -> Request? {
        var buffer = Data()
        var tmp = [UInt8](repeating: 0, count: 8192)
        let sep = Data("\r\n\r\n".utf8)
        var headerEnd: Data.Index? = nil

        while headerEnd == nil {
            let n = Darwin.recv(fd, &tmp, tmp.count, 0)
            if n <= 0 { return nil }
            buffer.append(tmp, count: n)
            if let r = buffer.range(of: sep) {
                headerEnd = r.upperBound
            }
            if buffer.count > 2 * 1024 * 1024 { return nil }
        }

        guard let end = headerEnd else { return nil }
        let headerData = buffer.subdata(in: 0..<end)
        var bodyData = buffer.subdata(in: end..<buffer.count)

        guard let headerStr = String(data: headerData, encoding: .utf8) else { return nil }
        let lines = headerStr.components(separatedBy: "\r\n")
        guard let reqLine = lines.first else { return nil }
        let parts = reqLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }

        let method = String(parts[0])
        let target = String(parts[1])
        let path: String
        let query: String
        if let q = target.firstIndex(of: "?") {
            path = String(target[..<q])
            query = String(target[target.index(after: q)...])
        } else {
            path = target
            query = ""
        }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() where !line.isEmpty {
            if let colon = line.firstIndex(of: ":") {
                let k = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                headers[k] = v
            }
        }

        if let clStr = headers["content-length"], let cl = Int(clStr), cl > bodyData.count {
            while bodyData.count < cl {
                let n = Darwin.recv(fd, &tmp, min(tmp.count, cl - bodyData.count), 0)
                if n <= 0 { break }
                bodyData.append(tmp, count: n)
            }
        }

        return Request(method: method, target: target, path: path, query: query, headers: headers, body: bodyData)
    }

    private func writeResponse(fd: Int32, resp: Response) {
        let contentLen = resp.declaredContentLength ?? resp.body.count
        var raw = "HTTP/1.1 \(resp.status) \(resp.reason)\r\n"
        raw += "Content-Length: \(contentLen)\r\n"
        raw += "Connection: close\r\n"
        for (k, v) in resp.headers {
            raw += "\(k): \(v)\r\n"
        }
        raw += "\r\n"

        var payload = Data(raw.utf8)
        payload.append(resp.body)

        payload.withUnsafeBytes { ptr in
            guard let base = ptr.baseAddress else { return }
            var sent = 0
            while sent < payload.count {
                let n = Darwin.send(fd, base.advanced(by: sent), payload.count - sent, 0)
                if n <= 0 { break }
                sent += n
            }
        }
    }

    /// Helper to serve a byte buffer supporting `Range: bytes=start-end` (206 Partial Content).
    static func serveRange(data: Data, request: Request, truncateRatio: Double? = nil) -> Response {
        let total = data.count
        if let rangeHeader = request.headers["range"], rangeHeader.lowercased().hasPrefix("bytes=") {
            let spec = rangeHeader.dropFirst(6)
            let pieces = spec.split(separator: "-", omittingEmptySubsequences: false)
            if pieces.count == 2, let start = Int(pieces[0]), start >= 0, start < total {
                let end = pieces[1].isEmpty ? (total - 1) : min(total - 1, Int(pieces[1]) ?? (total - 1))
                if end >= start {
                    let slice = data.subdata(in: start..<(end + 1))
                    let fullLen = slice.count
                    let actualBody: Data
                    if let ratio = truncateRatio, ratio > 0, ratio < 1.0 {
                        actualBody = slice.prefix(max(1, Int(Double(fullLen) * ratio)))
                    } else {
                        actualBody = slice
                    }
                    return Response(
                        status: 206,
                        reason: "Partial Content",
                        headers: [
                            "Accept-Ranges": "bytes",
                            "Content-Range": "bytes \(start)-\(end)/\(total)",
                            "Content-Type": "application/octet-stream",
                        ],
                        body: actualBody,
                        declaredContentLength: fullLen
                    )
                }
            }
        }
        return Response(
            status: 200,
            reason: "OK",
            headers: [
                "Accept-Ranges": "bytes",
                "Content-Type": "application/octet-stream",
            ],
            body: data
        )
    }
}
