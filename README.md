# 鸽子下载 for macOS（GeZi-downloader-macOS）

> **原生 macOS 四网盘高速下载器** —— 夸克 / UC / 阿里云盘 / 迅雷云盘，
> 基于原版 Windows 项目 [huaotem-bot/GeZi-downloader](https://github.com/huaotem-bot/GeZi-downloader)（v2.4.4）使用 **100% 原生 Swift（SwiftUI + AppKit + Network.framework + WebKit + Vision + CryptoKit）** 完整移植，**零外部第三方代码依赖**。

<p align="center">
  <img src="Resources/app-logo.png" width="120" alt="鸽子下载 for macOS">
</p>
<p align="center">
  <img src="https://img.shields.io/badge/macOS-14.0%2B-blue" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Swift-5.9%2B-orange" alt="Swift 5.9+">
  <img src="https://img.shields.io/badge/Dependencies-0%20External-brightgreen" alt="Zero Dependencies">
  <img src="https://img.shields.io/badge/License-AGPL--3.0--or--later-red" alt="AGPL-3.0-or-later">
</p>

---

## 📸 界面预览（macOS 原生 Retina 实机截图）

| 分享链接解析与多选下载（浅色模式） | 高并发多段分片任务与脱敏日志（深色模式） |
|---|---|
| ![下载页](docs/screenshots/01-download-light.png) | ![任务页](docs/screenshots/02-tasks-dark.png) |

| 四网盘账号中心与协议能力（深色模式） | 三档并发、磁盘检测与 IINA 边下边播（浅色模式） |
|---|---|
| ![账号中心](docs/screenshots/03-login-dark.png) | ![设置页](docs/screenshots/04-settings-light.png) |

---

## ✨ 核心特性

### 高并发原生下载引擎
- **强制 HTTP/1.1 独立连接池**：底层采用 Apple `Network.framework`（`NWConnection`）强制 ALPN 协商 `"http/1.1"`，避免 `URLSession` HTTP/2 多路复用导致单 TCP 被网盘 CDN 限速
- **统一共写与磁头友好写合并**：POSIX `pwrite` 共享文件落盘，通过 IOKit 自动识别 SSD 与 HDD，内置有界合并写缓冲与背压（SSD 256 MB / HDD 512 MB）
- **四网盘独立连接预算**：夸克默认 512 / UC 默认 256 / 阿里云盘默认 64 / 迅雷云盘默认 16，提供 **标准（512）/ 输出（1024）/ 超载（3000）** 三档速度档位
- **动态分片窃取与同龄中位数看门狗**：支持分片动态二分窃取，消除下载尾延迟；自动驱逐慢速僵尸连接；永不丢弃半程已下载数据；Early EOF 严格判定重试
- **原子断点续传与 403 动态续链**：`.geziresume` 通过 `fsync` + `rename` 原子写入，直链过期自动回调刷新直链继续下载；「取消」立即彻底清理本地残留
- **快速 / 严格双模校验**：默认毫秒级结构与长度校验；严格模式支持多算法流式哈希校验（SHA-256 / SHA-1 / MD5）与 4 段随机 Range 抽样校验

### 四网盘协议与多账号体验
| 网盘 | 免转存下载 | 登录方式 | 协议要点 |
|---|---|---|---|
| **夸克网盘** | ✅ 支持 | 原生 App 扫码 / 内嵌登录 / 粘贴 Cookie | Apple BoringSSL TLS 1.3 原生直连，支持 `__puus` 自动续期 |
| **UC 网盘** | ✅ 支持 | 内嵌登录 / 粘贴完整 Cookie | `pc-api.uc.cn`、`x-csrf-token`、`POST v2/detail` |
| **阿里云盘** | ❌ 需转存（自动清理） | 内嵌登录 / 粘贴 `refresh_token` | 纯 Swift 256 位 `secp256k1` 设备会话签名、`driveMigrate`、SHA-1 校验 |
| **迅雷云盘** | ❌ 需转存（自动清理） | 内嵌登录 / 短信登录 / 账号密码 / 令牌 | 10 轮 MD5 风控签名、`WKWebView` 自动采集 `captcha_token`、延时清理 |

### macOS 原生体验
- **凭证安全加密**：macOS Keychain + CryptoKit `AES-256-GCM` 加密持久化（无 Keychain 环境下自动降级为 `0600` 权限密钥文件）
- **会话隔离内嵌登录**：四家网盘各自拥有独立 `WKWebsiteDataStore(forIdentifier:)`，互不干扰也不污染 Safari
- **原生二维码识别**：基于 Apple `Vision` 与 `CoreImage`，支持 `⌘V` 粘贴截图、拖拽二维码图片或选择文件直接解析
- **边下边播**：解析 MP4 尾部 `moov` 原子并优先预取，自动检测 **IINA / VLC** 并支持自定义 `.app` 播放器
- **菜单栏常驻 + 悬浮小窗 + 防休眠**：支持 `NSStatusItem` 实时网速显示、`NSPanel` 置顶悬浮小窗与 `IOKit` 防休眠电源断言
- **风控参谋与脱敏诊断**：基于 30 天衰减样本提示各网盘安全并发与红线；一键导出自动脱敏（隐藏 Cookie/Token/JWT）的诊断报告
- **完整外观与交互**：浅色 / 深色 / 跟随系统；`⇧` / `⌘` 多选文件；直链导出支持 `aria2c`、`curl`、Motrix GUI、带文件名及纯直链 5 种格式

---

## 🖥 系统要求

| 项目 | 要求 |
|---|---|
| 操作系统 | **macOS 14.0 (Sonoma) 或更高版本** |
| 处理器架构 | Apple Silicon (`arm64`) 与 Intel (`x86_64`) 均支持 |
| 构建环境（源码编译） | Xcode 15.3+ 或 Swift 5.9+ Command Line Tools |
| 播放器（可选） | **IINA** 或 **VLC**（仅边下边播功能推荐安装） |

---

## 🚀 安装与运行

### 方式一：下载预编译发行包（推荐）

1. 前往 [Releases](https://github.com/sumomoshinqi/GeZi-downloader-macOS/releases) 下载对应架构的 `GeZi-v2.4.4-macos-arm64.dmg` 或 `.zip`
2. 将 `GeZi.app` 拖入 `/Applications` 文件夹
3. 首次打开若 macOS 提示「未验证的开发者」（开源自签名应用未购买 Apple 公证证书），请在终端执行：
   ```bash
   xattr -dr com.apple.quarantine /Applications/GeZi.app
   ```
   或在「系统设置 → 隐私与安全性」中点击「仍要打开」

### 方式二：从源码构建、测试与打包

```bash
# 1. 克隆仓库
git clone https://github.com/sumomoshinqi/GeZi-downloader-macOS.git
cd GeZi-downloader-macOS

# 2. 编译 Release 版本（要求 0 警告 0 错误）
swift build -c release

# 3. 运行全部自动化单元测试、协议契约测试与引擎集成测试
swift test

# 4. 运行核心自检工具
.build/release/gezi-probe selfcheck

# 5. 直接运行 macOS 应用
swift run -c release GeZi

# 6. 打包 .app / .zip / .dmg + SHA256SUMS.txt + CycloneDX 1.5 SBOM
python3 tools/package_release.py --out artifacts
```

---

## 🧱 项目结构

```text
GeZi-downloader-macOS/
├── Package.swift                       # SwiftPM 工程定义（零外部依赖）
├── Sources/
│   ├── GeZiCore/                       # 核心模型、纯 Swift secp256k1、Keychain 加密、调度与工具
│   ├── GeZiProviders/                  # 夸克 / UC / 阿里云盘 / 迅雷四网盘协议、口令与二维码服务
│   ├── GeZiDownloadEngine/             # HTTP/1.1 多连接引擎、共写缓冲、断点续传、MP4 moov、校验器
│   ├── GeZiProbe/                      # 命令行自检与网盘连通性探测工具（gezi-probe）
│   └── GeZiApp/                        # 原生 SwiftUI + AppKit 界面、菜单栏、悬浮小窗与 WKWebView 登录
├── Tests/GeZiTests/                    # XCTest 单元测试、MockHttpServer 契约与下载引擎集成测试
├── Resources/                          # Info.plist 与应用图标源图
├── tools/package_release.py            # macOS 发布打包（.app/.zip/.dmg/SHA256/AGPL SBOM/隐私门禁）
├── docs/                               # 架构说明、多网盘协议文档、测试与发布检查清单
├── .github/workflows/build.yml         # macOS CI 门禁（构建 + 测试 + 打包）
├── LICENSE                             # GNU Affero General Public License v3.0 全文
├── THIRD-PARTY-NOTICES.md              # 上游声明、零依赖替代说明与开源致谢
└── 使用手册.md                          # macOS 版完整中文使用手册
```

---

## 📜 许可证与版权声明

本项目延续原版许可证，以 **GNU Affero General Public License v3.0 or later（AGPL-3.0-or-later）** 开源发布，完整条款见 [LICENSE](LICENSE)。

```text
GeZi for macOS —— 多网盘下载器 (Multi-cloud downloader for macOS)
Copyright (C) 2026 Yi Yuan (Original GeZi-downloader for Windows)
Copyright (C) 2026 sumomoshinqi (macOS native port)

This program is free software: you can redistribute it and/or modify
it under the terms of the GNU Affero General Public License as published by
the Free Software Foundation, either version 3 of the License, or
(at your option) any later version.

This program is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
GNU Affero General Public License for more details.

You should have received a copy of the GNU Affero General Public License
along with this program.  If not, see <https://www.gnu.org/licenses/agpl-3.0>.
```

- 依据 **AGPL-3.0 第 5 条与第 13 条**：任何对本项目的修改、重新分发或作为网络服务对外提供，均必须以 AGPL-3.0（或更新版本）公开完整源代码并保留全部版权与修改声明。
- 完整的上游声明、Apple 系统框架说明以及开源参考致谢（含 `huaotem-bot/GeZi-downloader`、`LinkSwift`、`YunX`、`wenxi`、`QuarkDownloader` 等）请参阅 [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)。

---

## ⚠️ 免责声明

1. 本项目**仅供学习与技术研究**使用。
2. 本项目调用各网盘非公开客户端/网页接口，可能随网盘服务端变更而失效。
3. 请勿将本软件用于**商业用途**，或用于**侵犯他人版权 / 违反服务条款**的行为。
4. 使用者应自行承担因使用本软件产生的一切后果，原版作者与移植维护者均不承担任何责任。
5. 下载内容的版权归原权利人所有，请严格遵守所在地区法律法规。
