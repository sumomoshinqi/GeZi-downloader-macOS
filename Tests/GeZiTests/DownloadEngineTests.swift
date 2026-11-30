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

import XCTest
import CryptoKit
import GeZiCore
import GeZiDownloadEngine

final class DownloadEngineTests: XCTestCase {

    private func makePayload(size: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: size)
        for i in 0..<size {
            bytes[i] = UInt8((i * 131 + 17) & 0xFF)
        }
        return Data(bytes)
    }

    private func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - 1. Multi-connection Download + Exact Strict SHA-256 Verification

    func testMultiConnectionDownloadAndStrictSha256() async throws {
        let payload = makePayload(size: 1_500_000) // 1.5 MB
        let expectedSha = sha256Hex(payload)

        let server = try MockHttpServer { req in
            MockHttpServer.serveRange(data: payload, request: req)
        }
        defer { server.stop() }

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("gezi-dl-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let dest = tmpDir.appendingPathComponent("payload.bin").path

        let spec = DownloadJobSpec(
            panKind: .aliyun,
            fileName: "payload.bin",
            destinationPath: dest,
            initialUrl: "\(server.baseUrl)/file.bin",
            expectedSize: Int64(payload.count),
            sourceKey: "test:1",
            maxConnections: 8,
            strictVerify: true,
            expectedSha256: expectedSha
        )

        let downloader = FusionDownloader(spec: spec)
        let outcome = await downloader.run()
        guard case .completed(let total, _, let detail) = outcome else {
            return XCTFail("Expected .completed, got \(outcome)")
        }
        XCTAssertEqual(total, Int64(payload.count))
        XCTAssertTrue(detail.contains("SHA-256"))

        let written = try Data(contentsOf: URL(fileURLWithPath: dest))
        XCTAssertEqual(written, payload)
        XCTAssertFalse(FileManager.default.fileExists(atPath: FileResumeStore.statePath(for: dest)))
    }

    // MARK: - 2. Early EOF Truncation Recovery (Must Retry and Complete Cleanly)

    private final class AtomicCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var _val = 0
        func increment() -> Int {
            lock.withLock {
                _val += 1
                return _val
            }
        }
        var value: Int {
            lock.withLock { _val }
        }
    }

    func testEarlyEofTruncationRecoversWithoutCorruption() async throws {
        let payload = makePayload(size: 512_000)
        let expectedSha = sha256Hex(payload)

        let rangeCounter = AtomicCounter()

        let server = try MockHttpServer { req in
            if req.headers["range"] != nil {
                let idx = rangeCounter.increment()
                // Truncate the first two Range responses at 40% to simulate CDN early EOF!
                if idx <= 2 {
                    return MockHttpServer.serveRange(data: payload, request: req, truncateRatio: 0.4)
                }
            }
            return MockHttpServer.serveRange(data: payload, request: req)
        }
        defer { server.stop() }

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("gezi-eof-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let dest = tmpDir.appendingPathComponent("eof.bin").path

        let spec = DownloadJobSpec(
            panKind: .uc,
            fileName: "eof.bin",
            destinationPath: dest,
            initialUrl: "\(server.baseUrl)/eof.bin",
            expectedSize: Int64(payload.count),
            sourceKey: "test:eof",
            maxConnections: 4,
            strictVerify: true,
            expectedSha256: expectedSha
        )

        let outcome = await FusionDownloader(spec: spec).run()
        guard case .completed(let total, _, _) = outcome else {
            return XCTFail("Expected recovery to .completed, got \(outcome)")
        }
        XCTAssertEqual(total, Int64(payload.count))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: dest)), payload)
    }

    // MARK: - 3. 403 Dynamic Link Refresh Callback

    func test403ExpiredLinkRefreshesDynamically() async throws {
        let payload = makePayload(size: 400_000)
        let server = try MockHttpServer { req in
            if req.path == "/expired" {
                return .text("Link expired", status: 403)
            }
            return MockHttpServer.serveRange(data: payload, request: req)
        }
        defer { server.stop() }

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("gezi-403-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let dest = tmpDir.appendingPathComponent("refresh.bin").path

        let refreshCounter = AtomicCounter()
        let spec = DownloadJobSpec(
            panKind: .quark,
            fileName: "refresh.bin",
            destinationPath: dest,
            initialUrl: "\(server.baseUrl)/expired",
            expectedSize: Int64(payload.count),
            sourceKey: "test:403",
            maxConnections: 4
        )
        let downloader = FusionDownloader(spec: spec, refreshLink: {
            _ = refreshCounter.increment()
            return "\(server.baseUrl)/fresh"
        })
        let outcome = await downloader.run()
        guard case .completed(let total, _, _) = outcome else {
            return XCTFail("Expected .completed after link refresh, got \(outcome)")
        }
        XCTAssertEqual(total, Int64(payload.count))
        XCTAssertGreaterThanOrEqual(refreshCounter.value, 1)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: dest)), payload)
    }

    // MARK: - 4. Atomic .geziresume Persistence & Cross-Session Resume

    func testResumeStoreRoundTripAndCrossSessionResume() async throws {
        let payload = makePayload(size: 600_000)
        let server = try MockHttpServer { req in
            MockHttpServer.serveRange(data: payload, request: req)
        }
        defer { server.stop() }

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("gezi-resume-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let dest = tmpDir.appendingPathComponent("resumed.bin").path

        // Pre-populate first half on disk + valid atomic .geziresume state
        let half = 300_000
        var partial = Data(count: payload.count)
        partial.replaceSubrange(0..<half, with: payload.subdata(in: 0..<half))
        try partial.write(to: URL(fileURLWithPath: dest))

        let state = ResumeState(
            totalBytes: Int64(payload.count),
            sourceKey: "test:resume",
            chunks: [
                ResumeChunk(start: 0, end: Int64(half - 1), position: Int64(half)),
                ResumeChunk(start: Int64(half), end: Int64(payload.count - 1), position: 0),
            ]
        )
        FileResumeStore.save(state, for: dest)
        let loaded = FileResumeStore.load(for: dest)
        XCTAssertEqual(loaded?.downloadedBytes, Int64(half))

        // Run downloader: should only download the remaining half!
        let spec = DownloadJobSpec(
            panKind: .aliyun,
            fileName: "resumed.bin",
            destinationPath: dest,
            initialUrl: "\(server.baseUrl)/resumed.bin",
            expectedSize: Int64(payload.count),
            sourceKey: "test:resume",
            maxConnections: 4,
            strictVerify: true,
            expectedSha256: sha256Hex(payload)
        )
        let outcome = await FusionDownloader(spec: spec).run()
        guard case .completed(let total, _, _) = outcome else {
            return XCTFail("Expected .completed on resume, got \(outcome)")
        }
        XCTAssertEqual(total, Int64(payload.count))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: dest)), payload)

        // Verify none of the Range requests redownloaded offset 0 (preflight probe is 0-0 only)
        let nonProbeRanges = server.recordedRequests.compactMap { $0.headers["range"] }.filter { $0 != "bytes=0-0" }
        XCTAssertFalse(nonProbeRanges.isEmpty)
        for r in nonProbeRanges {
            XCTAssertFalse(r.hasPrefix("bytes=0-"), "Completed first half must NOT be redownloaded: \(r)")
        }
    }

    // MARK: - 5. Mp4Moov & ThreadAllocator & IntegrityVerifier Skipped

    func testMp4MoovHeadVsTailParsing() {
        XCTAssertTrue(Mp4Moov.looksLikeMp4("video.mp4"))
        XCTAssertTrue(Mp4Moov.looksLikeMp4("clip.MOV?sign=1"))
        XCTAssertFalse(Mp4Moov.looksLikeMp4("archive.zip"))

        func box(_ type: String, size: UInt32) -> Data {
            var d = Data()
            var be = size.bigEndian
            d.append(Data(bytes: &be, count: 4))
            d.append(Data(type.utf8))
            if size > 8 { d.append(Data(count: Int(size) - 8)) }
            return d
        }

        // Faststart: ftyp (24) + moov (40) -> findMdatEnd returns nil
        var faststart = box("ftyp", size: 24)
        faststart.append(box("moov", size: 40))
        XCTAssertNil(Mp4Moov.findMdatEnd(head: faststart, totalSize: 1000))

        // Tail moov: ftyp (24) + mdat (900) + moov (76) = 1000
        var head = box("ftyp", size: 24)
        var mdatSize = UInt32(900).bigEndian
        head.append(Data(bytes: &mdatSize, count: 4))
        head.append(Data("mdat".utf8))
        XCTAssertEqual(Mp4Moov.findMdatEnd(head: head, totalSize: 1000), 924)

        let tailData = box("moov", size: 76)
        let info = Mp4Moov.findMoovInTail(tail: tailData, tailStartOffset: 924, totalSize: 1000)
        XCTAssertEqual(info, Mp4MoovInfo(offset: 924, size: 76, isAtTail: true))
    }

    func testThreadAllocatorProportionalAndWaveAllocation() {
        // Single file uses perFileCap up to budget
        XCTAssertEqual(ThreadAllocator.allocate(sizes: [100_000_000], perFileCap: 512, budget: 4096, concurrency: 3), [512])

        // Multiple files divide budget proportionally with floor
        let alloc = ThreadAllocator.allocate(
            sizes: [10_000_000, 90_000_000],
            perFileCap: 512,
            budget: 200,
            minPerFile: 16,
            concurrency: 2
        )
        XCTAssertEqual(alloc.reduce(0, +), 200)
        XCTAssertGreaterThanOrEqual(alloc[0], 16)
        XCTAssertGreaterThan(alloc[1], alloc[0])
    }

    func testIntegrityVerifierZeroSamplesReportsSkipped() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("gezi-verify-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let file = tmpDir.appendingPathComponent("sample.bin").path
        try Data("hello world".utf8).write(to: URL(fileURLWithPath: file))

        // Unreachable sampling URL on Quark (untrusted md5) -> 0 samples obtained -> MUST report .skipped, never false .passed!
        let outcome = await IntegrityVerifier.verify(
            filePath: file,
            expectedTotalBytes: 11,
            chunks: [ResumeChunk(start: 0, end: 10, position: 11)],
            panKind: .quark,
            strictMode: true,
            sampleUrl: "http://127.0.0.1:1/unreachable"
        )
        XCTAssertEqual(outcome.status, VerificationOutcome.Status.skipped)
    }
}
