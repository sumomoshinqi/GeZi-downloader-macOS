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
import IOKit
import IOKit.storage

/// Detects whether a destination path resides on an SSD or rotational HDD on macOS via `statfs` + IOKit.
public enum DiskMediaKind: String, Sendable {
    case ssd = "固态硬盘 (SSD)"
    case hdd = "机械硬盘 (HDD)"
    case unknown = "未知介质"
}

public enum DiskMedia {
    public static func detect(forPath path: String) -> DiskMediaKind {
        var target = path
        let fm = FileManager.default
        while !target.isEmpty && !fm.fileExists(atPath: target) {
            let parent = (target as NSString).deletingLastPathComponent
            if parent == target { break }
            target = parent
        }
        if target.isEmpty { target = "/" }

        var fs = statfs()
        guard statfs(target, &fs) == 0 else { return .ssd }

        let mountFrom = withUnsafePointer(to: &fs.f_mntfromname) { ptr -> String in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { cstr in
                String(cString: cstr)
            }
        }
        // e.g. "/dev/disk3s5" -> "disk3s5"
        let bsdName: String
        if mountFrom.hasPrefix("/dev/") {
            bsdName = String(mountFrom.dropFirst("/dev/".count))
        } else {
            return .ssd
        }

        if let solidState = querySolidState(bsdName: bsdName) {
            return solidState ? .ssd : .hdd
        }
        // Strip partition suffix (disk3s5 -> disk3) and retry
        if let sRange = bsdName.range(of: #"^disk\d+"#, options: .regularExpression) {
            let wholeDisk = String(bsdName[sRange])
            if let solidState = querySolidState(bsdName: wholeDisk) {
                return solidState ? .ssd : .hdd
            }
        }
        return .ssd
    }

    private static func querySolidState(bsdName: String) -> Bool? {
        guard let matching = IOBSDNameMatching(kIOMainPortDefault, 0, bsdName) else { return nil }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        if let val = IORegistryEntrySearchCFProperty(
            service,
            kIOServicePlane,
            "Device Characteristics" as CFString,
            kCFAllocatorDefault,
            IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
        ) as? [String: Any],
           let medium = val["Medium Type"] as? String {
            let lower = medium.lowercased()
            if lower.contains("solid") { return true }
            if lower.contains("rotational") { return false }
        }

        if let solid = IORegistryEntrySearchCFProperty(
            service,
            kIOServicePlane,
            "Solid State" as CFString,
            kCFAllocatorDefault,
            IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
        ) as? Bool {
            return solid
        }
        return nil
    }
}
