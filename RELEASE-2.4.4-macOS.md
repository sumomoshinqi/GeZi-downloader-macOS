# GeZi for macOS v2.4.4 发布说明

基于原版 Windows [huaotem-bot/GeZi-downloader v2.4.4](https://github.com/huaotem-bot/GeZi-downloader/releases/tag/v2.4.4)（commit `b6ff5f3`）的 **首个 macOS 原生 Swift 完整移植版本**。

## 核心亮点

- **100% 原生 macOS 架构（零外部第三方包）**：使用 Swift 5.9+、SwiftUI、AppKit、Network.framework、WebKit、Vision、CoreImage、CryptoKit、Security 与 IOKit 重构，无需 `.NET`、无需 `OpenSSL DLL`、无需 `WebView2`、无需 `ZXing.Net`。
- **HTTP/1.1 独立多连接下载引擎**：通过 `NWConnection` 强制 ALPN `"http/1.1"`，突破 HTTP/2 多路复用单连接限速；支持分片动态窃取、同龄中位数看门狗、Early EOF 严格重试、403 动态续链与原子 `.geziresume` 断点续传。
- **四网盘协议完整对齐 v2.4.4**：
  - 夸克网盘：原生 Apple TLS 1.3 直连扫码登录与免转存下载、`__puus` 单飞自动续期。
  - UC 网盘：`pc-api.uc.cn`、`x-csrf-token`、`POST v2/detail` 与免转存下载。
  - 阿里云盘：纯 Swift 256 位 `secp256k1` + RFC 6979 设备会话签名、`driveMigrate` 资源盘识别、SHA-1 精确校验。
  - 迅雷云盘：10 轮 MD5 风控签名、原生短信/密码与网页内嵌登录、隐藏 `WKWebView` 自动续期 `captcha_token`、延时清理临时副本。
- **macOS 桌面深度适配**：菜单栏实时网速常驻、置顶悬浮小窗、IOKit 防休眠、Keychain + AES-256-GCM 凭证加密、IINA/VLC 边下边播、Apple Vision 本地扫码、脱敏诊断报告导出。
- **许可证与合规同步**：全仓源码、应用内「关于」页、`LICENSE`、`THIRD-PARTY-NOTICES.md` 及 CycloneDX 1.5 `sbom.json` 全部对齐 **AGPL-3.0-or-later**，完整保留原作者 Yi Yuan 版权并声明 macOS 移植修改版权。

## 校验与安装

下载对应架构的 `.dmg` 或 `.zip` 后，可通过 `SHA256SUMS.txt` 校验完整性：

```bash
shasum -a 256 -c SHA256SUMS.txt
```

首次运行若遇 macOS 未公证拦截，请执行：

```bash
xattr -dr com.apple.quarantine /Applications/GeZi.app
```
