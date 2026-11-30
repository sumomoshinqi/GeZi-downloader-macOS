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
import GeZiCore

/// Result of post-download file integrity verification.
public struct VerificationOutcome: Equatable, Sendable {
    public enum Status: String, Sendable {
        case passed = "通过"
        case skipped = "跳过"
        case failed = "失败"
    }

    public let status: Status
    public let detail: String

    public init(status: Status, detail: String) {
        self.status = status
        self.detail = detail
    }
}

/// Fast & Strict post-download integrity verifier.
///
/// - Fast mode (default, millisecond-level): verifies triple structural invariants
///   (all chunks full + contiguous coverage `[0, total-1]` + exact on-disk file length).
/// - Strict mode: additionally computes streaming SHA-256 / SHA-1 / MD5 (passing if ANY
///   expected hash matches, preventing Aliyun SHA-1-in-MD5 false failures) and supports
///   4-segment random range sampling (honestly reporting `.skipped` if 0 samples were obtained).
public enum IntegrityVerifier {
    public static func verify(
        filePath: String,
        expectedTotalBytes: Int64,
        chunks: [ResumeChunk],
        panKind: PanKind,
        expectedMd5: String? = nil,
        expectedSha1: String? = nil,
        expectedSha256: String? = nil,
        strictMode: Bool = false,
        sampleUrl: String? = nil,
        sampleHeaders: [String: String] = [:],
        useSystemProxy: Bool = false
    ) async -> VerificationOutcome {
        // 1) Triple structural check (always enforced)
        if expectedTotalBytes > 0 {
            let state = ResumeState(totalBytes: expectedTotalBytes, chunks: chunks)
            guard state.isComplete else {
                return VerificationOutcome(
                    status: .failed,
                    detail: "分片覆盖不完整（已写 \(state.downloadedBytes) / 期望 \(expectedTotalBytes)）"
                )
            }
        }

        guard let attrs = try? FileManager.default.attributesOfItem(atPath: filePath),
              let actualSize = (attrs[.size] as? NSNumber)?.int64Value else {
            return VerificationOutcome(status: .failed, detail: "目标文件不存在或无法读取属性")
        }

        if expectedTotalBytes > 0 && actualSize != expectedTotalBytes {
            return VerificationOutcome(
                status: .failed,
                detail: "文件总长不符（实际 \(actualSize) 字节 != 期望 \(expectedTotalBytes) 字节）"
            )
        }

        guard strictMode else {
            return VerificationOutcome(status: .passed, detail: "快速校验通过（分片完整 + 长度吻合）")
        }

        // 2) Strict mode: multi-algorithm hash check if provider hash is trusted and supplied
        let hashes = collectExpectedHashes(md5: expectedMd5, sha1: expectedSha1, sha256: expectedSha256)
        if DownloadSizing.trustsExpectedHash(panKind: panKind), !hashes.isEmpty {
            do {
                let computed = try computeMultiHash(filePath: filePath)
                if let exp256 = hashes["sha256"], computed.sha256 == exp256 {
                    return VerificationOutcome(status: .passed, detail: "严格校验通过（SHA-256 一致）")
                }
                if let exp1 = hashes["sha1"], computed.sha1 == exp1 {
                    return VerificationOutcome(status: .passed, detail: "严格校验通过（SHA-1 一致）")
                }
                if let expMd5 = hashes["md5"], computed.md5 == expMd5 {
                    return VerificationOutcome(status: .passed, detail: "严格校验通过（MD5 一致）")
                }
                // Cross-check in case a provider placed SHA-1 or SHA-256 into the md5 field
                let allExpected = Set(hashes.values)
                if allExpected.contains(computed.sha256) || allExpected.contains(computed.sha1) || allExpected.contains(computed.md5) {
                    return VerificationOutcome(status: .passed, detail: "严格校验通过（多算法哈希匹配）")
                }
                return VerificationOutcome(status: .failed, detail: "严格校验失败：文件内容哈希与网盘元数据不一致")
            } catch {
                return VerificationOutcome(status: .failed, detail: "计算文件哈希失败：\(error.localizedDescription)")
            }
        }

        // 3) Strict mode fallback: 4-segment random range sampling when remote hash unavailable/untrusted
        if let sampleUrl, !sampleUrl.isEmpty, actualSize > 0 {
            return await verifyBySampling(
                filePath: filePath,
                totalSize: actualSize,
                url: sampleUrl,
                headers: sampleHeaders,
                useSystemProxy: useSystemProxy
            )
        }

        return VerificationOutcome(status: .skipped, detail: "网盘未提供可信哈希，已完成长度与分片完整性校验")
    }

    public struct MultiHash: Equatable, Sendable {
        public let sha256: String
        public let sha1: String
        public let md5: String
    }

    public static func computeMultiHash(filePath: String) throws -> MultiHash {
        guard let fh = FileHandle(forReadingAtPath: filePath) else {
            throw PanApiError("无法打开文件进行哈希校验")
        }
        defer { try? fh.close() }

        var h256 = SHA256()
        var h1 = Insecure.SHA1()
        var hMd5 = Insecure.MD5()

        while true {
            let chunk = try fh.read(upToCount: 1024 * 1024)
            guard let chunk, !chunk.isEmpty else { break }
            h256.update(data: chunk)
            h1.update(data: chunk)
            hMd5.update(data: chunk)
        }

        return MultiHash(
            sha256: h256.finalize().map { String(format: "%02x", $0) }.joined(),
            sha1: h1.finalize().map { String(format: "%02x", $0) }.joined(),
            md5: hMd5.finalize().map { String(format: "%02x", $0) }.joined()
        )
    }

    private static func verifyBySampling(
        filePath: String,
        totalSize: Int64,
        url: String,
        headers: [String: String],
        useSystemProxy: Bool
    ) async -> VerificationOutcome {
        let sampleLen: Int64 = min(4096, totalSize)
        var offsets: [Int64] = [0]
        if totalSize > sampleLen * 4 {
            offsets.append(totalSize / 3)
            offsets.append((totalSize * 2) / 3)
            offsets.append(totalSize - sampleLen)
        } else if totalSize > sampleLen {
            offsets.append(totalSize - sampleLen)
        }

        guard let fh = FileHandle(forReadingAtPath: filePath) else {
            return VerificationOutcome(status: .failed, detail: "抽样复核无法读取本地文件")
        }
        defer { try? fh.close() }

        var checked = 0
        for off in offsets {
            let end = min(totalSize - 1, off + sampleLen - 1)
            do {
                let remote = try await HttpRangeTransport.fetchRangeData(
                    url: url,
                    start: off,
                    end: end,
                    headers: headers,
                    useSystemProxy: useSystemProxy,
                    timeout: 15
                )
                try fh.seek(toOffset: UInt64(off))
                let local = try fh.read(upToCount: remote.count) ?? Data()
                if local != remote {
                    return VerificationOutcome(status: .failed, detail: "抽样复核失败：偏移 \(off) 字节内容与远端不符")
                }
                checked += 1
            } catch {
                continue
            }
        }

        // Critical v2.4.4 fix: NEVER claim passed if 0 samples were fetched!
        if checked == 0 {
            return VerificationOutcome(status: .skipped, detail: "抽样复核跳过（未能从远端取回样本）")
        }
        return VerificationOutcome(status: .passed, detail: "抽样复核通过（\(checked)/\(offsets.count) 段一致）")
    }

    private static func collectExpectedHashes(md5: String?, sha1: String?, sha256: String?) -> [String: String] {
        var map: [String: String] = [:]
        if let v = normalizeHash(md5) { map["md5"] = v }
        if let v = normalizeHash(sha1) { map["sha1"] = v }
        if let v = normalizeHash(sha256) { map["sha256"] = v }
        return map
    }

    private static func normalizeHash(_ raw: String?) -> String? {
        guard let s = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              s.count == 32 || s.count == 40 || s.count == 64 else {
            return nil
        }
        let isHex = s.unicodeScalars.allSatisfy { v in
            let u = v.value
            return (u >= 0x30 && u <= 0x39) || (u >= 0x61 && u <= 0x66)
        }
        return isHex ? s : nil
    }
}
