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

import SwiftUI
import GeZiCore

public struct LoginView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.colorScheme) private var scheme

    @State private var showQuarkQrSheet = false
    @State private var webLoginPan: PanKind? = nil
    @State private var accountListPan: PanKind? = nil
    @State private var manualPastePan: PanKind? = nil
    @State private var manualCredentialText: String = ""
    @State private var showXunleiAccountSheet = false

    public init() {}

    public var body: some View {
        let p = GeZiPalette.for(scheme)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("多网盘账号中心")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundColor(p.textPrimary)
                        Text("各网盘会话相互隔离，所有凭证均经由 macOS Keychain + AES-256-GCM 本地加密保存。")
                            .font(.system(size: 12))
                            .foregroundColor(p.textSecondary)
                    }
                    Spacer()
                    Button {
                        Task { await appState.validateAllConfiguredAccounts() }
                    } label: {
                        Label("全部刷新状态", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(GeZiSecondaryButtonStyle())
                }

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                    ForEach(PanKind.allCases) { kind in
                        panCard(kind: kind, p: p)
                    }
                }
            }
            .padding(18)
        }
        .background(p.appBg)
        .sheet(isPresented: $showQuarkQrSheet) {
            QrLoginSheet { cookie in
                Task { await appState.applyCredential(cookie, for: .quark) }
            }
        }
        .sheet(item: $webLoginPan) { pan in
            WebLoginSheet(
                kind: pan,
                clearSessionOnStart: true,
                onCaptured: { cred in
                    Task { await appState.applyCredential(cred, for: pan) }
                },
                onLog: { msg in
                    appState.appendLog(msg)
                }
            )
        }
        .sheet(item: $accountListPan) { pan in
            AccountListSheet(panKind: pan)
                .environmentObject(appState)
        }
        .sheet(isPresented: $showXunleiAccountSheet) {
            XunleiAccountLoginSheet()
                .environmentObject(appState)
        }
        .sheet(item: $manualPastePan) { pan in
            manualPasteSheet(pan: pan, p: p)
        }
    }

    // MARK: - Single Cloud Drive Card

    private func panCard(kind: PanKind, p: GeZiPalette) -> some View {
        let st = appState.accountStatus[kind] ?? AccountStatus()
        let savedCount = appState.accounts.filter { $0.panKind == kind }.count

        return GeZiCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                // Header row
                HStack(spacing: 12) {
                    AvatarBadgeView(
                        name: st.isLoggedIn ? st.nickname : kind.shortName,
                        avatarUrl: st.isLoggedIn ? st.avatarUrl : "",
                        size: 42
                    )

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(kind.displayName)
                                .font(.system(size: 14.5, weight: .bold))
                                .foregroundColor(p.textPrimary)
                            statusBadge(st: st, p: p)
                        }
                        if st.isLoggedIn {
                            Text(st.nickname.isEmpty ? "已登录" : st.nickname)
                                .font(.system(size: 12))
                                .foregroundColor(p.textSecondary)
                                .lineLimit(1)
                        } else if !st.errorText.isEmpty {
                            Text(st.errorText)
                                .font(.system(size: 11.5))
                                .foregroundColor(p.danger)
                                .lineLimit(2)
                        } else {
                            Text(loginSubtitle(for: kind))
                                .font(.system(size: 11.5))
                                .foregroundColor(p.textTertiary)
                        }
                    }

                    Spacer()
                }

                // Capacity bar
                if st.isLoggedIn && st.space.total > 0 {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text("网盘容量")
                                .font(.system(size: 11))
                                .foregroundColor(p.textTertiary)
                            Spacer()
                            Text("\(FormatUtil.size(st.space.used)) / \(FormatUtil.size(st.space.total))")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(p.textSecondary)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(p.surfaceSunken).frame(height: 6)
                                Capsule()
                                    .fill(p.capacityColor(ratio: st.space.usedRatio))
                                    .frame(width: max(4, geo.size.width * st.space.usedRatio), height: 6)
                            }
                        }
                        .frame(height: 6)
                    }
                } else {
                    Text(protocolCapabilityHint(for: kind))
                        .font(.system(size: 11.5))
                        .foregroundColor(p.textTertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 10)
                        .background(p.surfaceSunken)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                }

                Divider()

                // Action buttons
                HStack(spacing: 7) {
                    switch kind {
                    case .quark:
                        Button("扫码登录") { showQuarkQrSheet = true }
                            .buttonStyle(GeZiSolidButtonStyle())
                        Button("内嵌登录") { webLoginPan = .quark }
                            .buttonStyle(GeZiSecondaryButtonStyle())
                    case .uc:
                        Button("内嵌登录") { webLoginPan = .uc }
                            .buttonStyle(GeZiSolidButtonStyle())
                    case .aliyun:
                        Button("内嵌登录") { webLoginPan = .aliyun }
                            .buttonStyle(GeZiSolidButtonStyle())
                    case .xunlei:
                        Button("内嵌登录") { webLoginPan = .xunlei }
                            .buttonStyle(GeZiSolidButtonStyle())
                        Button("短信/密码") { showXunleiAccountSheet = true }
                            .buttonStyle(GeZiSecondaryButtonStyle())
                    }

                    Button("手动粘贴") {
                        manualCredentialText = ""
                        manualPastePan = kind
                    }
                    .buttonStyle(GeZiSecondaryButtonStyle())

                    Spacer()
                }

                HStack(spacing: 8) {
                    Button {
                        accountListPan = kind
                    } label: {
                        Label("账号列表 (\(savedCount))", systemImage: "person.2")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.plain)
                    .foregroundColor(p.primary)

                    Spacer()

                    if appState.settings.hasCredential(for: kind) {
                        Button("验证") {
                            Task { await appState.validateAccount(for: kind) }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(p.textSecondary)

                        Button("退出") {
                            appState.logout(kind: kind)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(p.danger)
                    }
                }
            }
        }
    }

    private func statusBadge(st: AccountStatus, p: GeZiPalette) -> some View {
        let label: String
        let fg: Color
        let bg: Color
        if st.isValidating {
            label = "验证中…"
            fg = p.primary; bg = p.primaryLight
        } else if st.isLoggedIn {
            label = "已登录"
            fg = p.success; bg = p.success.opacity(0.14)
        } else {
            label = "未登录"
            fg = p.textTertiary; bg = p.surfaceSunken
        }
        return Text(label)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundColor(fg)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(bg)
            .clipShape(Capsule())
    }

    private func loginSubtitle(for kind: PanKind) -> String {
        switch kind {
        case .quark: return "支持夸克 App 扫码、内嵌浏览器或粘贴 Cookie"
        case .uc: return "支持 UC 网页内嵌登录或粘贴完整 Cookie"
        case .aliyun: return "支持内嵌网页自动抓取或粘贴 refresh_token"
        case .xunlei: return "支持网页内嵌、手机短信/密码登录或粘贴令牌"
        }
    }

    private func protocolCapabilityHint(for kind: PanKind) -> String {
        switch kind {
        case .quark: return "支持免转存下载 · 默认 512 路并发 · 原生 TLS 直连"
        case .uc: return "支持免转存下载 · 默认 256 路并发 · 原生 SHA-1/MD5 校验"
        case .aliyun: return "内置 secp256k1 设备会话签名 · 默认 64 路并发 · SHA-1 校验"
        case .xunlei: return "内置 10 轮风控签名 & 无感刷新 · 默认 16 路并发"
        }
    }

    private func manualPasteSheet(pan: PanKind, p: GeZiPalette) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("手动导入 \(pan.displayName) 凭证")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(p.textPrimary)
            Text(manualInstruction(for: pan))
                .font(.system(size: 12))
                .foregroundColor(p.textSecondary)
            TextEditor(text: $manualCredentialText)
                .font(.system(size: 12, design: .monospaced))
                .padding(8)
                .background(p.surface)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.borderStrong, lineWidth: 1))
                .frame(height: 150)
            HStack {
                Spacer()
                Button("取消") { manualPastePan = nil }
                    .buttonStyle(GeZiSecondaryButtonStyle())
                Button("保存并验证") {
                    let text = manualCredentialText.trimmingCharacters(in: .whitespacesAndNewlines)
                    manualPastePan = nil
                    if !text.isEmpty {
                        Task { await appState.applyCredential(text, for: pan) }
                    }
                }
                .buttonStyle(GeZiSolidButtonStyle())
            }
        }
        .padding(20)
        .frame(width: 540)
        .background(p.appBg)
    }

    private func manualInstruction(for pan: PanKind) -> String {
        switch pan {
        case .quark: return "粘贴 pan.quark.cn 的完整 Cookie（必须包含 __pus 与 __puus）。"
        case .uc: return "粘贴 drive.uc.cn 的完整 Cookie（必须包含 __pus 与 __puus）。"
        case .aliyun: return "粘贴阿里云盘 refresh_token（或以 at: 开头的 access_token）。"
        case .xunlei: return "粘贴迅雷云盘 pan_token（或完整 xlrec:... 记录）。"
        }
    }
}
