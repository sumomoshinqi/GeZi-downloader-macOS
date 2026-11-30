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
import SwiftUI
import AppKit
import WebKit
import GeZiCore
import GeZiProviders

/// Deterministic per-pan `WKWebsiteDataStore` identifiers so each cloud drive's
/// embedded login session is isolated from Safari and from other cloud drives.
public enum PanWebDataStore {
    private static let uuids: [PanKind: UUID] = [
        .quark: UUID(uuidString: "A10E4B10-5E6A-4A91-9A2D-111111111100")!,
        .uc: UUID(uuidString: "A10E4B10-5E6A-4A91-9A2D-111111111101")!,
        .aliyun: UUID(uuidString: "A10E4B10-5E6A-4A91-9A2D-111111111102")!,
        .xunlei: UUID(uuidString: "A10E4B10-5E6A-4A91-9A2D-111111111103")!,
    ]

    @MainActor
    public static func store(for kind: PanKind) -> WKWebsiteDataStore {
        let id = uuids[kind] ?? uuids[.quark]!
        return WKWebsiteDataStore(forIdentifier: id)
    }

    @MainActor
    public static func clearSession(for kind: PanKind) async {
        let ds = store(for: kind)
        let types: Set<String> = [
            WKWebsiteDataTypeCookies,
            WKWebsiteDataTypeLocalStorage,
            WKWebsiteDataTypeSessionStorage,
            WKWebsiteDataTypeIndexedDBDatabases,
        ]
        await ds.removeData(ofTypes: types, modifiedSince: .distantPast)
    }
}

/// Battle-tested JavaScript token extractors ported directly from upstream `WebLoginWindow.cs`.
public enum PanWebScripts {
    public static let desktopUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 " +
        "(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    public static let aliyunTokenScript = """
    (function(){
      try{
        function store(name){ try{ return window[name]; }catch(e){ return null; } }
        function get(name, key){ var s=store(name); if(!s) return null; try{ return s.getItem(key); }catch(e){ return null; } }
        function keysOf(name){ var out=[]; var s=store(name); if(!s) return out; try{ for(var i=0;i<s.length;i++) out.push(s.key(i)); }catch(e){} return out; }
        function parse(v){ if(!v) return null; try{ return JSON.parse(v); }catch(e){ return null; } }
        function fields(o, depth){
          if(!o || depth>4) return null;
          if(typeof o==='string'){ return fields(parse(o), depth+1); }
          if(Array.isArray(o)){ for(var i=0;i<o.length;i++){ var r=fields(o[i],depth+1); if(r) return r; } return null; }
          if(typeof o!=='object') return null;
          var a=o.access_token||o.accessToken||'';
          var r=o.refresh_token||o.refreshToken||'';
          if(typeof a==='string' && typeof r==='string' && (a||r)) return {a:a,r:r};
          var nest=o.credentials||o.token||o.data||o.tokenInfo;
          if(nest) return fields(nest, depth+1);
          return null;
        }
        function good(t, min){
          if(!t||typeof t!=='string') return '';
          t=t.trim();
          if(t.length<min || t==='null' || t==='undefined') return '';
          return t;
        }
        var STORES=['sessionStorage','localStorage'];
        var KEYS=['token','aliyundrive_token','aliyun_token','token_v2','openToken'];
        var bestAccess='';
        for(var si=0; si<STORES.length; si++){
          for(var ki=0; ki<KEYS.length; ki++){
            var f=fields(parse(get(STORES[si],KEYS[ki])),0);
            if(!f) continue;
            var r=good(f.r,60);
            if(r) return 'rt:'+r;
            var a=good(f.a,60);
            if(a && !bestAccess) bestAccess=a;
          }
        }
        for(var sj=0; sj<STORES.length; sj++){
          var ks=keysOf(STORES[sj]);
          for(var j=0;j<ks.length;j++){
            var k=ks[j]||'';
            if(k.toLowerCase().indexOf('token')<0) continue;
            var f2=fields(parse(get(STORES[sj],k)),0);
            if(!f2) continue;
            var r2=good(f2.r,60);
            if(r2) return 'rt:'+r2;
            var a2=good(f2.a,60);
            if(a2 && !bestAccess) bestAccess=a2;
          }
        }
        return bestAccess ? ('at:'+bestAccess) : '';
      }catch(e){ return ''; }
    })()
    """

    public static let xunleiTokenScript = """
    (function(){
      try{
        var CID='Xqp0kJBXWhwaTpB6';
        function get(store,key){ try{ return store.getItem(key); }catch(e){ return null; } }
        function raw(k){ var v=get(localStorage,k); if(v) return v; return get(sessionStorage,k)||null; }
        function allKeys(){
          var out=[];
          try{ for(var i=0;i<localStorage.length;i++) out.push(localStorage.key(i)); }catch(x){}
          try{ for(var j=0;j<sessionStorage.length;j++) out.push(sessionStorage.key(j)); }catch(x){}
          return out;
        }
        function parseObj(v){ if(!v||typeof v!=='string') return null; try{ var o=JSON.parse(v); return (o&&typeof o==='object')?o:null; }catch(e){ return null; } }
        function hasToken(o){ return !!(o&&typeof o==='object'&&(o.access_token||o.accessToken||o.token)); }
        function deep(o,d){
          if(!o||d>4) return null;
          if(typeof o==='string'){ var p=parseObj(o); return p?deep(p,d+1):null; }
          if(Array.isArray(o)){ for(var i=0;i<o.length;i++){ var r=deep(o[i],d+1); if(hasToken(r)) return r; } return null; }
          if(typeof o!=='object') return null;
          if(hasToken(o)) return o;
          var names=['credentials','token','data','auth','value'];
          for(var k=0;k<names.length;k++){ if(o[names[k]]){ var r2=deep(o[names[k]],d+1); if(hasToken(r2)) return r2; } }
          return null;
        }
        function str(o,names){ for(var i=0;i<names.length;i++){ var v=o[names[i]]; if(typeof v==='string'&&v.trim()) return v.trim(); } return ''; }
        function good(t){ if(!t||typeof t!=='string') return ''; t=t.trim(); if(t.length<16||t==='null'||t==='undefined') return ''; return t; }
        var sub=raw('current_sub')||'';
        var cands=[];
        if(sub) cands.push('credentials_'+CID+'@'+sub);
        cands.push('credentials_'+CID);
        var o=null;
        for(var i=0;i<cands.length;i++){ var p=deep(parseObj(raw(cands[i])),0); if(hasToken(p)){ o=p; break; } }
        if(!o){
          var ks=allKeys();
          for(var j=0;j<ks.length;j++){
            var k=(''+ks[j]).toLowerCase();
            if(k.indexOf('credential')<0&&k.indexOf('xunlei')<0) continue;
            var p2=deep(parseObj(raw(ks[j])),0);
            if(hasToken(p2)){ o=p2; break; }
          }
        }
        if(!o) return '';
        var at=good(str(o,['access_token','accessToken','token']));
        if(!at) return '';
        var rt=good(str(o,['refresh_token','refreshToken']));
        var sb=str(o,['sub'])||sub;
        var cap='';
        try{
          var ckeys=['captcha_'+CID];
          var allks=allKeys();
          for(var q=0;q<allks.length;q++){ var qk=(''+allks[q]); if(qk.lastIndexOf('captcha_',0)===0) ckeys.push(qk); }
          for(var r=0;r<ckeys.length && !cap;r++){
            var c=parseObj(raw(ckeys[r]));
            if(c&&c.token){
              var exp=c.expires_at?Date.parse(c.expires_at):0;
              if(!exp||exp>Date.now()) cap=good(''+c.token);
            }
          }
        }catch(e){}
        var dev='';
        try{ var dv=raw('deviceid'); if(dv) dev=good(''+dv); }catch(e){}
        if(!dev){
          try{
            var cs=(''+document.cookie).split(';');
            for(var m=0;m<cs.length;m++){
              var d=cs[m].replace(/^\\s+/,'');
              if(d.indexOf('deviceid=')===0){ dev=good(d.substring(9)); break; }
            }
          }catch(e){}
        }
        return 'xlrec:'+[at,rt,sb,dev,cap].join('|');
      }catch(e){ return ''; }
    })()
    """

    public static func loginUrl(for kind: PanKind) -> String {
        switch kind {
        case .quark: return "https://pan.quark.cn/"
        case .uc: return UcConstants.loginUrl
        case .aliyun: return "https://www.alipan.com/drive"
        case .xunlei: return "https://pan.xunlei.com/"
        }
    }
}

/// Native macOS hidden `WKWebView` Xunlei web captcha_token & deviceid fetcher.
@MainActor
public final class XunleiWebCaptchaFetcher {
    public static let shared = XunleiWebCaptchaFetcher()
    public var isLoginSheetOpen: Bool = false

    public func fetch(clientId: String) async -> (captcha: String?, deviceId: String?, altDeviceId: String?) {
        guard !isLoginSheetOpen else { return (nil, nil, nil) }

        let config = WKWebViewConfiguration()
        config.websiteDataStore = PanWebDataStore.store(for: .xunlei)
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 420, height: 320), configuration: config)
        web.customUserAgent = PanWebScripts.desktopUserAgent

        let win = NSWindow(
            contentRect: NSRect(x: -5000, y: -5000, width: 420, height: 320),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.contentView = web
        win.orderBack(nil)
        defer {
            web.stopLoading()
            win.orderOut(nil)
        }

        if let url = URL(string: "https://pan.xunlei.com/") {
            web.load(URLRequest(url: url))
        }

        let cid = clientId.isEmpty ? XunleiConstants.clientId : clientId
        let keys = cid == XunleiConstants.clientId
            ? ["captcha_\(cid)"]
            : ["captcha_\(cid)", "captcha_\(XunleiConstants.clientId)"]

        let deadline = Date().addingTimeInterval(25)
        var reloaded = false
        while Date() < deadline {
            try? await Task.sleep(nanoseconds: 700_000_000)

            var capJson: String? = nil
            var hitKey: String? = nil
            for key in keys {
                let js = "(function(){try{return localStorage.getItem('\(key)')||'';}catch(e){return '';}})()"
                if let val = try? await web.evaluateJavaScript(js) as? String, !val.isEmpty {
                    capJson = val
                    hitKey = key
                    break
                }
            }
            guard let json = capJson, let obj = PanJson.deserialize(json),
                  let token = PanJson.asString(PanJson.get(obj, "token")), token.count >= 16 else {
                continue
            }

            let expStr = PanJson.asString(PanJson.get(obj, "expires_at"))
            let expDate = XunleiProtocol.parseJsExpiresAt(expStr)
            let expired = (expDate == nil) || (expDate! <= Date().addingTimeInterval(-5))
            if expired {
                if !reloaded, let key = hitKey {
                    reloaded = true
                    _ = try? await web.evaluateJavaScript("try{localStorage.removeItem('\(key)');}catch(e){}")
                    web.reload()
                }
                continue
            }

            let lsDev = (try? await web.evaluateJavaScript("try{localStorage.getItem('deviceid')||''}catch(e){''}") as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let cookies = await config.websiteDataStore.httpCookieStore.allCookies()
            let rawCookieDev = cookies.first { $0.name == "deviceid" && $0.domain.contains("xunlei") }?.value
            let cookieDev = XunleiProtocol.normalizeCookieDeviceId(rawCookieDev) ?? ""

            let primary = !lsDev.isEmpty ? lsDev : cookieDev
            let alt = (!lsDev.isEmpty && !cookieDev.isEmpty && cookieDev != lsDev) ? cookieDev : nil
            return (token, primary.isEmpty ? nil : primary, alt)
        }
        return (nil, nil, nil)
    }
}

/// Embedded `WKWebView` login sheet for Quark, UC, Aliyun, and Xunlei.
public struct WebLoginSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    public let kind: PanKind
    public let clearSessionOnStart: Bool
    public let onCaptured: (String) -> Void
    public let onLog: (String) -> Void

    @State private var statusText: String = "正在加载登录页面…"
    @State private var statusOk: Bool = false
    @State private var showManualPaste: Bool = false
    @State private var manualText: String = ""
    @State private var webViewRef: WKWebView? = nil
    @State private var pollTask: Task<Void, Never>? = nil
    @State private var lastFailedCred: String = ""
    @State private var lastValidateAt: Date = .distantPast

    public init(
        kind: PanKind,
        clearSessionOnStart: Bool = true,
        onCaptured: @escaping (String) -> Void,
        onLog: @escaping (String) -> Void
    ) {
        self.kind = kind
        self.clearSessionOnStart = clearSessionOnStart
        self.onCaptured = onCaptured
        self.onLog = onLog
    }

    public var body: some View {
        let p = GeZiPalette.for(scheme)
        VStack(spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(kind.displayName) · 内嵌登录")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(p.textPrimary)
                    HStack(spacing: 6) {
                        Circle()
                            .fill(statusOk ? p.success : p.primary)
                            .frame(width: 7, height: 7)
                        Text(statusText)
                            .font(.system(size: 12))
                            .foregroundColor(p.textSecondary)
                    }
                }
                Spacer()
                Button("手动导入凭证") { showManualPaste = true }
                    .buttonStyle(GeZiSecondaryButtonStyle())
                Button("取消") { dismiss() }
                    .buttonStyle(GeZiSecondaryButtonStyle())
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(p.appBg)

            Divider()

            // WKWebView body
            EmbeddedWKWebView(
                kind: kind,
                clearSessionOnStart: clearSessionOnStart,
                onReady: { wv in
                    self.webViewRef = wv
                    self.statusText = "请在下方页面完成登录，成功后本窗口将自动关闭"
                    startPolling()
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 920, height: 700)
        .onAppear {
            if kind == .xunlei { XunleiWebCaptchaFetcher.shared.isLoginSheetOpen = true }
        }
        .onDisappear {
            pollTask?.cancel()
            if kind == .xunlei { XunleiWebCaptchaFetcher.shared.isLoginSheetOpen = false }
        }
        .sheet(isPresented: $showManualPaste) {
            manualPasteView
        }
    }

    private var manualPasteView: some View {
        let p = GeZiPalette.for(scheme)
        return VStack(alignment: .leading, spacing: 12) {
            Text("手动导入 \(kind.displayName) 凭证")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(p.textPrimary)
            Text(manualHint)
                .font(.system(size: 12))
                .foregroundColor(p.textSecondary)
            TextEditor(text: $manualText)
                .font(.system(size: 12, design: .monospaced))
                .padding(8)
                .background(p.surface)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.borderStrong, lineWidth: 1))
                .frame(height: 150)
            HStack {
                Spacer()
                Button("取消") { showManualPaste = false }
                    .buttonStyle(GeZiSecondaryButtonStyle())
                Button("确定导入") {
                    let trimmed = manualText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        pollTask?.cancel()
                        showManualPaste = false
                        onCaptured(trimmed)
                        dismiss()
                    }
                }
                .buttonStyle(GeZiSolidButtonStyle())
            }
        }
        .padding(20)
        .frame(width: 560)
        .background(p.appBg)
    }

    private var manualHint: String {
        switch kind {
        case .quark: return "粘贴 pan.quark.cn 完整 Cookie（需包含 __pus 和 __puus）"
        case .uc: return "粘贴 drive.uc.cn 完整 Cookie（需包含 __pus 和 __puus）"
        case .aliyun: return "粘贴阿里云盘 refresh_token（或以 at: 开头的短期 access_token）"
        case .xunlei: return "粘贴迅雷云盘 pan_token（Authorization: Bearer 后的令牌）"
        }
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if Task.isCancelled { break }
                guard let wv = webViewRef else { continue }
                await pollOnce(webView: wv)
            }
        }
    }

    @MainActor
    private func pollOnce(webView: WKWebView) async {
        if kind == .aliyun || kind == .xunlei {
            let script = (kind == .aliyun) ? PanWebScripts.aliyunTokenScript : PanWebScripts.xunleiTokenScript
            guard let raw = try? await webView.evaluateJavaScript(script) as? String,
                  !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return
            }
            let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if token == lastFailedCred { return }
            if Date().timeIntervalSince(lastValidateAt) < 5.0 { return }
            lastValidateAt = Date()
            statusText = "检测到登录令牌，正在验证…"

            let (ok, nick) = await validateToken(token)
            if ok {
                statusOk = true
                statusText = "登录成功：\(nick)"
                onLog("[登录] \(kind.displayName) 内嵌登录成功：\(nick)")
                pollTask?.cancel()
                onCaptured(token)
                dismiss()
            } else {
                lastFailedCred = token
                statusText = "等待登录完成…"
            }
        } else {
            let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
            let domainMatch = kind == .uc ? "uc.cn" : "quark.cn"
            var map: [String: String] = [:]
            for c in cookies where c.domain.lowercased().contains(domainMatch) {
                map[c.name] = c.value
            }
            let ck = CookieText.join(map)
            guard UcDriveClient.looksLikeCompleteUcCookie(ck) else { return }
            if ck == lastFailedCred { return }
            if Date().timeIntervalSince(lastValidateAt) < 5.0 { return }
            lastValidateAt = Date()
            statusText = "检测到登录态，正在验证…"

            let (ok, nick) = await validateCookie(ck)
            if ok {
                statusOk = true
                statusText = "登录成功：\(nick)"
                onLog("[登录] \(kind.displayName) 内嵌登录成功：\(nick)")
                pollTask?.cancel()
                onCaptured(ck)
                dismiss()
            } else {
                lastFailedCred = ck
                statusText = "等待登录完成…"
            }
        }
    }

    private func validateCookie(_ cookie: String) async -> (Bool, String) {
        if kind == .uc {
            let uc = UcDriveClient(cookie: cookie)
            let res = await uc.validateCookie(cookie)
            return (res.ok, res.nick)
        } else {
            let q = QuarkClient(cookie: cookie, kind: .quark)
            return await q.validate()
        }
    }

    private func validateToken(_ token: String) async -> (Bool, String) {
        if kind == .aliyun {
            let short = token.hasPrefix("at:")
            let val = (token.hasPrefix("at:") || token.hasPrefix("rt:")) ? String(token.dropFirst(3)) : token
            let cli = short ? AliyunClient(accessToken: val) : AliyunClient(refreshToken: val)
            return await cli.validate()
        } else {
            if let rec = XunleiProtocol.parseRecord(token) {
                let cli = XunleiClient(panToken: rec.accessToken, captchaToken: rec.captchaToken, deviceId: rec.deviceId)
                return await cli.validate()
            }
            let cli = XunleiClient(panToken: token)
            return await cli.validate()
        }
    }
}

private struct EmbeddedWKWebView: NSViewRepresentable {
    let kind: PanKind
    let clearSessionOnStart: Bool
    let onReady: (WKWebView) -> Void

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = PanWebDataStore.store(for: kind)
        let web = WKWebView(frame: .zero, configuration: config)
        web.customUserAgent = PanWebScripts.desktopUserAgent

        Task { @MainActor in
            if clearSessionOnStart {
                await PanWebDataStore.clearSession(for: kind)
            }
            if let url = URL(string: PanWebScripts.loginUrl(for: kind)) {
                web.load(URLRequest(url: url))
            }
            onReady(web)
        }
        return web
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
