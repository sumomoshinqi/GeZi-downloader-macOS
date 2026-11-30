# 第三方组件与上游致谢声明（Third-Party Notices）

**鸽子下载 for macOS（GeZi-downloader-macOS）** 是基于原版 Windows 项目
[huaotem-bot/GeZi-downloader](https://github.com/huaotem-bot/GeZi-downloader)（v2.4.4）
的 macOS 原生 Swift 移植版。

> 本项目的源代码继续依据 **GNU Affero General Public License v3.0 or later（AGPL-3.0-or-later）**
> 发布（全文见根目录 `LICENSE` 与应用内 `LICENSE.txt`）。
>
> - 原版版权：Copyright (C) 2026 Yi Yuan（Original GeZi-downloader for Windows）
> - macOS 移植版版权：Copyright (C) 2026 sumomoshinqi（macOS native port）

---

## 一、上游项目声明（AGPL-3.0 §5 合规声明）

| 项目 | 原作者 | 仓库地址 | 许可证 | 关系说明 |
|---|---|---|---|---|
| GeZi-downloader (Windows) | Yi Yuan | <https://github.com/huaotem-bot/GeZi-downloader> | AGPL-3.0-or-later | 上游原版项目（基于 v2.4.4 / commit `b6ff5f3` 移植为 macOS 原生 Swift 实现） |

**修改说明（依据 AGPL-3.0 §5(a)）**：
本仓库于 2026 年将原版基于 Windows `.NET Framework 4.8 + WPF` 的架构完整移植为 macOS 原生 SwiftPM 工程（SwiftUI + AppKit + Network.framework + WebKit + Vision + CoreImage + CryptoKit + Security + IOKit），移除了所有 Windows 专有依赖与二进制组件，并补充了 macOS 打包脚本、自动化测试与平台适配功能。所有源文件均保留原版权声明并标注 macOS 移植版修改版权，整体继续以 AGPL-3.0-or-later 开源。

---

## 二、零第三方外部代码依赖声明

与原版 Windows 发行版不同，**GeZi-downloader-macOS 不引入任何第三方 SwiftPM 包、NuGet 包或预编译第三方动态库（零外部代码依赖）**。以下原版 Windows 第三方组件在 macOS 版本中均已被 **Apple macOS 系统框架** 或 **自研纯 Swift 代码** 完全替代，**不再随本项目分发**：

| 原版 Windows 组件 | macOS 替代方案 | 是否随本仓库分发 |
|---|---|---|
| ZXing.Net 0.16.11 (Apache-2.0) | Apple `Vision` (`VNDetectBarcodesRequest`) + `CoreImage` (`CIQRCodeGenerator`) | 否（系统内置框架） |
| OpenSSL 3.5.7 DLL (Apache-2.0) | Apple `Foundation.URLSession` / `Network.framework`（原生 BoringSSL TLS 1.3） | 否（系统内置框架） |
| Microsoft.Web.WebView2 (MIT) | Apple `WebKit` (`WKWebView` + `WKWebsiteDataStore`) | 否（系统内置框架） |
| .NET Framework 4.8 / VC++ Runtime | Apple macOS Swift Runtime + SwiftUI + AppKit | 否（系统内置框架） |
| Windows DPAPI (`ProtectedData`) | Apple `Security` (macOS Keychain) + `CryptoKit` (`AES.GCM`) | 否（系统内置框架） |
| Windows `ECDsaCng` / BouncyCastle | 自研纯 Swift 256 位 `secp256k1` + RFC 6979（`Sources/GeZiCore/Crypto/Secp256k1.swift`） | 本项目自有 AGPL-3.0 源码 |

---

## 三、所使用的 Apple macOS 系统框架（System Libraries）

依据 AGPL-3.0 §1（System Libraries 定义），本项目动态链接以下随 macOS 14+ 操作系统自带的 Apple 系统框架（不随本仓库分发）：

- `Foundation` / `SwiftUI` / `AppKit` / `Combine` / `UniformTypeIdentifiers` — 应用主体、界面与文件系统交互
- `Network` — 原生多路独立 TCP/TLS 连接与强制 `http/1.1` ALPN 协商
- `WebKit` — `WKWebView` 多网盘会话隔离内嵌登录与迅雷人机验证令牌采集
- `CryptoKit` / `Security` — 哈希校验（SHA-256 / SHA-1 / MD5）、HMAC-SHA256、AES-256-GCM 与 macOS Keychain 密钥托管
- `Vision` / `CoreImage` — 本地二维码图像识别与生成
- `IOKit` — 磁盘介质（SSD/HDD）识别与下载防休眠电源断言

---

## 四、参考与致谢（非代码依赖）

延续原版 `THIRD-PARTY-NOTICES.md` 的公开致谢，以下项目/资料在设计对标过程中仅作思路与文档参考，**未复制其源代码**，不构成本项目的代码依赖：

- `huaotem-bot/GeZi-downloader`（AGPL-3.0-or-later）—— 本项目直接上游，完整协议边界、调度策略与 UI 交互范式均源自原版。
- `hmjz100/LinkSwift` / `CYQawa/YunX` / `z7786/wenxi`（AGPL-3.0）—— 上游原版多网盘协议实现经验参考来源，本项目整体延续 AGPL-3.0-or-later 许可证。
- `H1d3rOne/QuarkDownloader`（MIT）—— 原版参考了客户端伪装 UA 的取值方式与直链导出命令格式。
- 通用开源下载器（aria2 / curl / wget2 等）—— 参考公开文档对标分片调度、Range 校验与并发策略。

如发现任何版权声明或合规遗漏，欢迎提交 Issue 指出，我们将第一时间核实修正。
