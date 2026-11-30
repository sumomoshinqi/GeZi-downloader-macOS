# 多网盘协议与 macOS 实测说明

四家网盘统一抽象于 `PanProvider` 协议（`Sources/GeZiProviders/PanProvider.swift`），与下载引擎完全解耦。

## 四网盘能力矩阵

| 网盘 | 域名入口 | 免转存下载 | 默认并发 | 哈希校验可信度 | 关键认证/风控机制 |
|---|---|---|---|---|---|
| 夸克网盘 | `drive-pc.quark.cn` / `pan.quark.cn` | ✅ 支持 | 512 | 元数据 md5 不可信（严格模式走 4 段抽样） | `__pus` + `__puus` Cookie、`__puus` 单飞自动续期、Apple TLS 1.3 原生通过 ALB |
| UC 网盘 | `pc-api.uc.cn` / `drive.uc.cn` | ✅ 支持 | 256 | ✅ 可信 | `pr=UCBrowser`、`x-csrf-token`（源自 `ctoken`）、`POST /1/clouddrive/share/sharepage/v2/detail` |
| 阿里云盘 | `api.aliyundrive.com` / `open.aliyundrive.com` | ❌ 需转存（自动清理） | 64 | ✅ `content_hash` 为 SHA-1 | OAuth `refresh_token` 单飞轮换、`driveMigrate` 资源盘定位、`secp256k1` 设备会话签名 |
| 迅雷云盘 | `api-pan.xunlei.com` / `xluser-ssl.xunlei.com` | ❌ 需转存（自动清理） | 16 | ✅ 可信 | `deviceSign` + 10 轮 MD5 `captchaSign`、`WKWebView` 自动续期 `captcha_token`、延时清理防 CDN 503 |

## 严格隔离约束

- **禁止 Cookie 泄漏**：下载阶段仅对夸克 / UC CDN 携带对应 Cookie；阿里云盘与迅雷云盘的预签名 CDN 链接**绝不附带**任何其他网盘的 Cookie。
- **延时清理临时转存**：转存产生的云盘临时副本（`storedId`）仅在下载完成、失败或取消后才触发异步删除，杜绝下载中途删文件引发大面积 403/503。

## 命令行连通性探针

可使用自带 `gezi-probe` 快速校验本机密码学实现与四网盘 HTTPS/TLS 连通性：

```bash
# 本地密码学、磁盘介质与 Keychain 加密自检
.build/release/gezi-probe selfcheck

# 检测网盘域名连通性（无需凭证）
.build/release/gezi-probe pan-probe
```
