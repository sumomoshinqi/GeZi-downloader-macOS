# GeZi for macOS 架构设计说明

本项目对应原版 Windows 五层架构，在 macOS 上以 **SwiftPM 多模块工程**（零外部依赖）重构，保证核心协议与下载引擎完全独立于界面层，便于命令行复用与单元测试。

## 模块分层

```text
GeZiApp (SwiftUI + AppKit + WebKit)
  ├── GeZiProviders (四网盘协议、分享口令、二维码编解码)
  ├── GeZiDownloadEngine (NWConnection HTTP/1.1 引擎、共享文件写缓冲、断点续传、校验)
  └── GeZiCore (模型、纯 Swift secp256k1、Keychain AES-256-GCM、预算/看门狗/风控参谋)

GeZiProbe (CLI 自检 & 协议探针)
  ├── GeZiProviders
  ├── GeZiDownloadEngine
  └── GeZiCore
```

## 关键工程决策

1. **为什么使用 `Network.framework`（`NWConnection`）而非仅靠 `URLSession`？**
   云盘 CDN（尤其是夸克）按单条 TCP 连接限速（约 64 KB/s）。`URLSession` 遇到支持 HTTP/2 的 CDN 时会自动把所有并发 Range 请求复用到同一条 TCP 连接上，导致提速失效。`HttpRangeTransport` 使用 `NWConnection` 并在 TLS 握手中显式设定 ALPN `"http/1.1"`，确保每个并发 Worker 独占一条真实 TCP 连接；仅在用户开启「使用系统代理」时回落至 `URLSession`。
2. **为什么自研纯 Swift `secp256k1`？**
   Apple `CryptoKit` 仅暴露 NIST 曲线（P-256 / P-384 / P-521）与 Curve25519，不提供 `secp256k1`。`Sources/GeZiCore/Crypto/Secp256k1.swift` 完整实现了 256 位无符号大数模运算、Jacobian 坐标倍点/点加、RFC 6979 确定性 HMAC-SHA256 随机数、低 S 规范化以及 Recovery ID 公钥恢复，保持零第三方包依赖。
3. **共享文件写入与背压**
   `SharedFileWriter` 基于 POSIX `pwrite` 向同一目标文件并发写任意偏移，并在内存中做有界写合并缓冲（SSD 上限 256 MB / HDD 上限 512 MB），写满时通过 `CheckedContinuation` 对网络读取施加背压，避免千路并发下的内存飙升。
4. **安全与隐私边界**
   - 凭证加密：`SecretProtector` 优先将 256-bit 主密钥存入 macOS Keychain，使用 `AES.GCM` 加密保存至 `~/Library/Application Support/GeZi/`。
   - 浏览器隔离：`PanWebDataStore` 为四家网盘分配固定独立 `UUID` 的 `WKWebsiteDataStore(forIdentifier:)`。
   - 日志脱敏：`LogRedactor` 对所有运行日志和导出的诊断报告执行幂等脱敏，抹除 `sign` / `token` / `Cookie` / `Authorization` / JWT，同时避免误伤普通英文单词。
