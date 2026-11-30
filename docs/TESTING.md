# 测试说明（macOS）

本项目采用 Swift 标准 `XCTest` 与内置无外网依赖的确定性 `MockHttpServer`（监听 `127.0.0.1:0`），确保离线环境与 GitHub Actions CI 均可稳定复现全部测试。

## 运行测试

```bash
# 运行全部 26 项自动化测试
swift test

# 运行核心自检工具
swift build -c release && .build/release/gezi-probe selfcheck
```

## 测试覆盖范围

1. **`CoreSupportTests`（12 项）**
   - 四网盘分享链接解析、阿里云盘 `/folder/` 子目录、防域名欺骗（拒绝 `evil-pan.quark.cn`、`pan.quark.cn.attacker.com`）、`pwd1234` 误抓防回归
   - 分享口令识别与中文口令判定
   - 三档速度档位与可见预设裁剪、连接预算、慢连接看门狗、风控参谋冷启动与红线压制
   - 幂等日志脱敏（防误伤 `design` / `signature_mode`）、路径穿越拦截、1024 进制格式化与 99.9% 截断百分比
   - 五种直链导出格式、`PartsSweeper` 防误删 `.part01.rar`、更新版本比较与资产后缀过滤（拒绝 `.sha256`）
2. **`CryptoTests`（3 项）**
   - 纯 Swift `secp256k1` RFC 6979 确定性签名、验签与公钥恢复自检
   - 迅雷 `deviceSign`（71 字符）、10 轮 `captchaSign`、`xlrec:` 序列化、Cookie `deviceid` 规范化、中文时区 `expires_at` 解析
   - `SecretProtector` AES-256-GCM 加密/解密与明文兼容回环
3. **`ProviderContractTests`（4 项）**
   - 基于本地 `MockHttpServer` 验证夸克免转存流程、UC `POST v2/detail` + `x-csrf-token`、阿里云盘 OAuth + `secp256k1` `create_session` + `content_hash -> sha1` 映射、迅雷 `pass_code_token` 子目录透传
4. **`DownloadEngineTests`（7 项）**
   - 8 路并发 Range 下载与严格 SHA-256 逐字节比对
   - CDN Early EOF 截断恢复（首两次 40% 提前断流后自动重试并无损完成）
   - 403 链接过期自动触发 `refreshLink` 回调续链完成
   - 原子 `.geziresume` 持久化与跨会话断点续传（断言已完成分片绝不重下）
   - MP4 头部 vs 尾部 `moov` 原子解析、比例/波次线程分配、严格抽样 0 样本如实报告 `.skipped`
