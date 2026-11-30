# macOS 发布前检查清单（Release Checklist）

每次发布新版本前，须逐项核对以下门禁：

## 1. 版本号与元数据同步
- [ ] `Resources/Info.plist`：`CFBundleShortVersionString` 与 `CFBundleVersion` 已更新
- [ ] `Sources/GeZiCore/Support/UpdatesAndDiagnostics.swift`：`GitHubReleaseChecker.currentVersion` 已同步
- [ ] `RELEASE-<ver>-macOS.md` 已编写并说明变更点

## 2. 编译、测试与自检
- [ ] `swift build -c release`：**0 错误、0 警告**
- [ ] `swift test`：全部用例通过，0 失败
- [ ] `.build/release/gezi-probe selfcheck`：退出码 0（secp256k1 / DiskMedia / SecretProtector 全通过）

## 3. 打包与安全隐私审计
- [ ] 运行 `python3 tools/package_release.py --out artifacts` 成功退出（0）
- [ ] 验证 `artifacts/GeZi.app`：`codesign --verify --deep --strict artifacts/GeZi.app` 通过
- [ ] 验证 `artifacts/SHA256SUMS.txt`：`cd artifacts && shasum -a 256 -c SHA256SUMS.txt` 全部 `OK`
- [ ] 检查 `artifacts/sbom.json`：许可证为 `AGPL-3.0-or-later`
- [ ] 确认发布包内**不含** `.dSYM`、`settings.json`、`accounts.json`、`.master.key` 或任何本地路径隐私

## 4. AGPL-3.0 开源合规同步
- [ ] 仓库根目录与 `.app/Contents/Resources/` 均包含最新 verbatim `LICENSE`（AGPL-3.0）
- [ ] `THIRD-PARTY-NOTICES.md` 与 `Sources/GeZiApp/Resources/THIRD-PARTY-NOTICES.txt` 内容一致且准确反映 macOS 零外部依赖事实
- [ ] 所有源码头保留原作者 `Yi Yuan` 版权及 macOS 移植版版权声明
- [ ] 应用内「关于」页展示完整版权、无担保声明、许可证全文查看器与上游链接
