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

/// Lenient dynamic JSON helpers matching upstream `PanJson` semantics
/// (cloud APIs frequently return sizes/booleans as either numbers or strings).
public enum PanJson {
    public static func deserialize(_ text: String) -> Any? {
        guard let data = text.data(using: .utf8), !data.isEmpty else { return nil }
        return try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    public static func deserialize(_ data: Data) -> Any? {
        guard !data.isEmpty else { return nil }
        return try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    public static func serialize(_ obj: Any) -> String {
        guard JSONSerialization.isValidJSONObject(obj),
              let data = try? JSONSerialization.data(withJSONObject: obj, options: []),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }

    public static func serializeData(_ obj: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: obj, options: [])) ?? Data("{}".utf8)
    }

    public static func asDict(_ obj: Any?) -> [String: Any]? {
        obj as? [String: Any]
    }

    public static func asArray(_ obj: Any?) -> [Any]? {
        obj as? [Any]
    }

    public static func get(_ obj: Any?, _ key: String) -> Any? {
        guard let dict = obj as? [String: Any] else { return nil }
        let val = dict[key]
        if val is NSNull { return nil }
        return val
    }

    public static func getPath(_ obj: Any?, _ keys: String...) -> Any? {
        var cur: Any? = obj
        for k in keys {
            cur = get(cur, k)
            if cur == nil { return nil }
        }
        return cur
    }

    public static func asString(_ obj: Any?) -> String? {
        if let s = obj as? String { return s }
        return nil
    }

    public static func asStringOrNumber(_ obj: Any?) -> String? {
        if let s = obj as? String { return s }
        if let n = obj as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            return n.stringValue
        }
        return nil
    }

    public static func asInt64(_ obj: Any?) -> Int64 {
        if let i = obj as? Int64 { return i }
        if let i = obj as? Int { return Int64(i) }
        if let n = obj as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? 1 : 0 }
            return n.int64Value
        }
        if let s = obj as? String {
            if let v = Int64(s.trimmingCharacters(in: .whitespaces)) { return v }
            if let d = Double(s.trimmingCharacters(in: .whitespaces)) { return Int64(d) }
        }
        return 0
    }

    public static func asInt(_ obj: Any?) -> Int {
        Int(clamping: asInt64(obj))
    }

    public static func asBool(_ obj: Any?) -> Bool {
        if let b = obj as? Bool { return b }
        if let n = obj as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue }
            return n.int64Value != 0
        }
        if let s = obj as? String {
            let t = s.trimmingCharacters(in: .whitespaces).lowercased()
            if t == "true" { return true }
            if t == "false" || t.isEmpty { return false }
            if let v = Int64(t) { return v != 0 }
        }
        return false
    }

    public static func looksLikeHtml(_ text: String) -> Bool {
        let head = text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200).lowercased()
        return head.hasPrefix("<!doctype") || head.hasPrefix("<html") || head.contains("<head>")
    }

    public static func truncate(_ text: String, max: Int = 200) -> String {
        guard text.count > max else { return text }
        return String(text.prefix(max)) + "…"
    }
}
