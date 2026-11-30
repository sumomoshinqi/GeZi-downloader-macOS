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
import GeZiProviders
import GeZiDownloadEngine

/// Command-line diagnostic & live cloud-drive probe tool (macOS equivalent of `GeZi.SelfTest pan-probe`).
///
/// Usage:
///   gezi-probe selfcheck
///   gezi-probe pan-probe <quark|uc|aliyun|xunlei> <share-url> <credential> [captcha-token]
@main
struct GeZiProbeCLI {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let cmd = args.first else {
            printUsage()
            exit(2)
        }

        switch cmd {
        case "selfcheck":
            let (ok, detail) = AliyunSignature.selfCheck()
            print("secp256k1 selfcheck: \(ok ? "PASS" : "FAIL") — \(detail)")
            let disk = DiskMedia.detect(forPath: NSHomeDirectory())
            print("Disk media (~): \(disk.rawValue)")
            let protected = SecretProtector.protect("gezi-mac-test-secret")
            let roundtrip = SecretProtector.unprotect(protected)
            let secOk = roundtrip == "gezi-mac-test-secret"
            print("SecretProtector: \(secOk ? "PASS" : "FAIL")")
            exit((ok && secOk) ? 0 : 1)

        case "pan-probe":
            guard args.count >= 4 else {
                printUsage()
                exit(2)
            }
            let panArg = args[1].lowercased()
            let urlArg = args[2]
            let credArg = args[3]
            let extraArg = args.count >= 5 ? args[4] : ""

            guard let ref = PanUrlParser.parse(urlArg) else {
                print("FAIL 无法识别分享链接: \(urlArg)")
                exit(3)
            }
            print("== 网盘: \(ref.kind.displayName)")
            print("OK   识别: shareId=\(ref.shareId) passcode=\(ref.hasPasscode ? "有" : "无")")

            let provider: PanProvider
            switch panArg {
            case "quark":
                provider = QuarkClient(cookie: credArg, kind: .quark)
            case "uc":
                provider = UcDriveClient(cookie: credArg)
            case "aliyun":
                provider = AliyunClient(refreshToken: credArg)
            case "xunlei":
                provider = XunleiClient(panToken: credArg, captchaToken: extraArg)
            default:
                print("FAIL 未知网盘类型: \(panArg)")
                exit(2)
            }

            print("OK   客户端就绪，能力: 免转存=\(provider.capabilities.transferFree) 需验证码=\(provider.capabilities.needsCaptcha)")
            do {
                let entries = try await provider.listShare(shareRef: ref, parentFid: ref.startFid)
                print("OK   列目录: \(entries.count) 项")
                for e in entries.prefix(10) {
                    print("       - \(e.name)  \(e.size) B  dir=\(e.isDir)  fid=\(e.fid.prefix(12))…")
                }
                if let firstFile = entries.first(where: { !$0.isDir }) {
                    let links = try await provider.getShareDownloadLinks(
                        shareRef: ref,
                        files: [firstFile],
                        transferFree: provider.capabilities.transferFree
                    )
                    if let link = links.first {
                        let host = URL(string: link.downloadUrl)?.host ?? "-"
                        print("OK   直链: host=\(host) size=\(link.size) hash=\(link.sha1 ?? link.md5 ?? "-")")
                        print("PROBE_OK")
                        if let sid = link.storedId, !sid.isEmpty {
                            await provider.cleanupStored(ids: [sid])
                        }
                        exit(0)
                    } else {
                        print("FAIL 未取到直链")
                        exit(5)
                    }
                } else {
                    print("OK   根目录仅有文件夹，跳过直链测试")
                    print("PROBE_OK")
                    exit(0)
                }
            } catch {
                print("FAIL \(error.localizedDescription)")
                exit(4)
            }

        default:
            printUsage()
            exit(2)
        }
    }

    static func printUsage() {
        print("""
        GeZi for macOS — 诊断与网盘探针工具 (AGPL-3.0)
        用法:
          gezi-probe selfcheck
          gezi-probe pan-probe <quark|uc|aliyun|xunlei> <share-url> <credential> [captcha-token]
        """)
    }
}
