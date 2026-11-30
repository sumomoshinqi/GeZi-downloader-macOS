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
import GeZiCore
import GeZiProviders

final class CoreSupportTests: XCTestCase {

    // MARK: - PanUrlParser

    func testPanUrlParserAllFourPansAndPasscodeExtraction() {
        let q = PanUrlParser.parse("我用夸克网盘分享了资料 https://pan.quark.cn/s/abc123def456 提取码：k9a2")
        XCTAssertEqual(q?.kind, .quark)
        XCTAssertEqual(q?.shareId, "abc123def456")
        XCTAssertEqual(q?.passcode, "k9a2")

        let u = PanUrlParser.parse("https://drive.uc.cn/s/uc99887766?pwd=xy12")
        XCTAssertEqual(u?.kind, .uc)
        XCTAssertEqual(u?.shareId, "uc99887766")
        XCTAssertEqual(u?.passcode, "xy12")

        let a = PanUrlParser.parse("https://www.alipan.com/s/aliShareKey99/folder/subDir01 提取码: 88ab")
        XCTAssertEqual(a?.kind, .aliyun)
        XCTAssertEqual(a?.shareId, "aliShareKey99")
        XCTAssertEqual(a?.startFid, "subDir01")
        XCTAssertEqual(a?.passcode, "88ab")

        let x = PanUrlParser.parse("https://pan.xunlei.com/s/VNabcDEF123456?pwd=5678")
        XCTAssertEqual(x?.kind, .xunlei)
        XCTAssertEqual(x?.shareId, "VNabcDEF123456")
        XCTAssertEqual(x?.passcode, "5678")
    }

    func testPanUrlParserRejectsDomainSpoofingAndFixesPwdLookbehindTrap() {
        // Domain spoof must be rejected
        XCTAssertNil(PanUrlParser.parse("https://evil-pan.quark.cn/s/abc123def456"))
        XCTAssertNil(PanUrlParser.parse("https://pan.quark.cn.attacker.com/s/abc123def456"))
        XCTAssertNil(PanUrlParser.parse("https://fakealipan.com/s/xyz999"))

        // ShareId ending with 'pwd1234' must NOT extract '1234' as passcode
        let trap = PanUrlParser.parse("https://pan.quark.cn/s/abc123pwd1234")
        XCTAssertEqual(trap?.shareId, "abc123pwd1234")
        XCTAssertEqual(trap?.passcode, "")
    }

    // MARK: - ShareCommandResolver

    func testShareCommandDetection() {
        XCTAssertTrue(ShareCommandResolver.looksLikeCommand("/~abc1234567890~:/"))
        XCTAssertTrue(ShareCommandResolver.looksLikeCommand("复制这段内容后打开迅雷，查看更方便 X1234567890"))
        XCTAssertTrue(ShareCommandResolver.looksLikeCommand("我用夸克网盘给你分享了「测试文件」，口令：/~abcd123456~:/"))
        XCTAssertTrue(ShareCommandResolver.looksLikeChineseCommand("电影资源2026"))
        XCTAssertFalse(ShareCommandResolver.looksLikeCommand("https://pan.quark.cn/s/abc123def456"))
        XCTAssertFalse(ShareCommandResolver.looksLikeCommand("hello world, just a normal sentence!"))
    }

    // MARK: - SpeedTier & PanConnBudget & SlowWatchdog & AdvisorEngine

    func testSpeedTierAndPresets() {
        XCTAssertEqual(SpeedTier.standard.ceiling, 512)
        XCTAssertEqual(SpeedTier.boost.ceiling, 1024)
        XCTAssertEqual(SpeedTier.overload.ceiling, 3000)

        let presets = [16, 64, 256, 512, 1024, 3000]
        XCTAssertEqual(SpeedTier.standard.visiblePresets(from: presets), [16, 64, 256, 512])
        XCTAssertEqual(SpeedTier.boost.visiblePresets(from: presets), [16, 64, 256, 512, 1024])
        XCTAssertEqual(SpeedTier.overload.visiblePresets(from: presets), presets)

        XCTAssertEqual(SpeedTier.standard.clamp(2048), 512)
        XCTAssertEqual(SpeedTier.overload.clamp(2048), 2048)
    }

    func testDownloadSizingAndSlowWatchdog() {
        XCTAssertFalse(DownloadSizing.trustsExpectedHash(panKind: .quark))
        XCTAssertTrue(DownloadSizing.trustsExpectedHash(panKind: .uc))
        XCTAssertTrue(DownloadSizing.trustsExpectedHash(panKind: .aliyun))
        XCTAssertTrue(DownloadSizing.trustsExpectedHash(panKind: .xunlei))

        XCTAssertEqual(DownloadSizing.memoryBufferBytes(isHdd: false), 256 * 1024 * 1024)
        XCTAssertEqual(DownloadSizing.memoryBufferBytes(isHdd: true), 512 * 1024 * 1024)

        XCTAssertEqual(SlowWatchdog.median([100, 300, 200]), 200)
        XCTAssertEqual(SlowWatchdog.median([100, 200, 300, 400]), 250)
        XCTAssertTrue(SlowWatchdog.shouldReconnect(bps: 1000, remainingBytes: 10_000, costMs: 1000))
        XCTAssertFalse(SlowWatchdog.shouldReconnect(bps: 1_000_000, remainingBytes: 10_000, costMs: 1000))
    }

    func testAdvisorEngineColdStartAndRedlineSuppression() {
        let now = Date()
        // Cold start (< 3 samples)
        let cold = AdvisorEngine.adviseFor(
            samples: [
                AdvisorSample(panKind: .quark, threads: 256, peakBps: 50_000_000, stalled: false, completed: true, timestamp: now),
                AdvisorSample(panKind: .quark, threads: 512, peakBps: 80_000_000, stalled: false, completed: true, timestamp: now),
            ],
            panKind: .quark,
            now: now
        )
        XCTAssertFalse(cold.ready)

        // Redline at 512 must suppress suggestion below 512
        let warm = AdvisorEngine.adviseFor(
            samples: [
                AdvisorSample(panKind: .quark, threads: 128, peakBps: 40_000_000, stalled: false, completed: true, timestamp: now),
                AdvisorSample(panKind: .quark, threads: 256, peakBps: 65_000_000, stalled: false, completed: true, timestamp: now),
                AdvisorSample(panKind: .quark, threads: 512, peakBps: 90_000_000, stalled: true, completed: false, timestamp: now),
            ],
            panKind: .quark,
            now: now
        )
        XCTAssertTrue(warm.ready)
        XCTAssertEqual(warm.redLine, 512)
        XCTAssertEqual(warm.suggestMax, 256)
        XCTAssertEqual(warm.suggestMin, 128)
    }

    // MARK: - LogRedactor, PathUtil, FormatUtil, LinkExporter, PartsSweeper, Updates

    func testLogRedactorIdempotencyAndNoFalsePositives() {
        let line = "GET https://cdn.example.com/file?sign=secret12345&token=abc999 Authorization: Bearer eyJhbGciOi.payload.sig __puus=mySecretCookieVal design=clean signature_mode=v2"
        let once = LogRedactor.redact(line)
        let twice = LogRedactor.redact(once)
        XCTAssertEqual(once, twice, "LogRedactor must be strictly idempotent")
        XCTAssertFalse(once.contains("secret12345"))
        XCTAssertFalse(once.contains("mySecretCookieVal"))
        XCTAssertFalse(once.contains("eyJhbGciOi.payload.sig"))
        // Must NOT falsely redact words containing 'sign' like 'design' or 'signature'
        XCTAssertTrue(once.contains("design=clean"))
        XCTAssertTrue(once.contains("signature_mode=v2"))
    }

    func testFormatUtilTruncatedPercentAndBase1024() {
        XCTAssertEqual(FormatUtil.percent(9999, 10000), "99.9%")
        XCTAssertEqual(FormatUtil.percent(10000, 10000), "100%")
        XCTAssertEqual(FormatUtil.size(1024), "1.00 KB")
        XCTAssertEqual(FormatUtil.size(1024 * 1024), "1.00 MB")
    }

    func testPathUtilSafeSanitizationAndTraversalPrevention() {
        let base = "/tmp/gezi-test-base"
        let safe = PathUtil.safeDestinationPath(baseDir: base, relativePath: "../../etc/passwd")
        XCTAssertTrue(safe.hasPrefix(base), "Must never escape download base directory")
        XCTAssertFalse(safe.contains(".."))
    }

    func testLinkExporterAllFormats() {
        let items = [LinkExporter.Item(url: "https://cdn.example.com/a.mp4", outputPath: "folder/a.mp4")]
        let aria = LinkExporter.build(items: items, userAgent: "UA/1", cookie: "__puus=1", referer: "https://pan.quark.cn/", format: .aria2)
        XCTAssertTrue(aria.contains("aria2c"))
        XCTAssertTrue(aria.contains("mkdir -p \"folder\""))
        XCTAssertTrue(aria.contains("Cookie: __puus=1"))

        let curl = LinkExporter.build(items: items, userAgent: "UA/1", cookie: "__puus=1", referer: "https://pan.quark.cn/", format: .curl)
        XCTAssertTrue(curl.contains("curl -L -C -"))

        let motrix = LinkExporter.build(items: items, userAgent: "UA/1", cookie: "__puus=1", referer: "https://pan.quark.cn/", format: .motrixGui)
        XCTAssertTrue(motrix.contains("【Cookie】"))
    }

    func testPartsSweeperSafetyAgainstMultiVolumeArchives() throws {
        XCTAssertFalse(PartsSweeper.isGeZiPartFile("/tmp/archive.part01.rar"))
        XCTAssertFalse(PartsSweeper.isGeZiPartFile("/tmp/movie.part2.zip"))
        XCTAssertFalse(PartsSweeper.isGeZiPartFile("/tmp/document.pdf"))
        XCTAssertTrue(PartsSweeper.isGeZiPartFile("/tmp/p000000"))
        XCTAssertTrue(PartsSweeper.isGeZiPartFile("/tmp/video.mp4.qmeta"))
        XCTAssertTrue(PartsSweeper.isGeZiPartFile("/tmp/video.mp4.geziresume.tmp"))

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("gezi-sweep-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let oldDate = Date().addingTimeInterval(-3 * 86400)
        let rarFile = tmpDir.appendingPathComponent("backup.part01.rar")
        let orphanFile = tmpDir.appendingPathComponent("p000042")
        let freshFile = tmpDir.appendingPathComponent("p000099")
        try Data("rar".utf8).write(to: rarFile)
        try Data("orphan".utf8).write(to: orphanFile)
        try Data("fresh".utf8).write(to: freshFile)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: rarFile.path)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: orphanFile.path)

        let res = PartsSweeper.sweep(directories: [tmpDir.path], maxAgeDays: 1)
        XCTAssertEqual(res.removed, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: rarFile.path), "Must NEVER delete .part01.rar")
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphanFile.path), "Must delete aged p000042")
        XCTAssertTrue(FileManager.default.fileExists(atPath: freshFile.path), "Must preserve fresh segment")
    }

    func testUpdateVersionAndAssetMatching() {
        XCTAssertTrue(UpdateVersion.parse("v2.5.0")! > UpdateVersion.parse("v2.4.4")!)
        XCTAssertEqual(UpdateVersion.parse("2.4.4-macos"), UpdateVersion(major: 2, minor: 4, patch: 4))

        XCTAssertTrue(UpdateAsset.isMacOSPackage("GeZi-v2.4.4-macos-arm64.zip"))
        XCTAssertTrue(UpdateAsset.isMacOSPackage("GeZi-v2.4.4-macos-arm64.dmg"))
        XCTAssertFalse(UpdateAsset.isMacOSPackage("GeZi-v2.4.4-macos-arm64.zip.sha256"))
        XCTAssertFalse(UpdateAsset.isMacOSPackage("SHA256SUMS.txt"))
        XCTAssertFalse(UpdateAsset.isMacOSPackage("sbom.json"))
    }
}
