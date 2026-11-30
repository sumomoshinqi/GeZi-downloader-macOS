#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# GeZi for macOS —— 多网盘下载器 (Multi-cloud downloader for macOS)
# Copyright (C) 2026 Yi Yuan (Original GeZi-downloader for Windows)
# Copyright (C) 2026 sumomoshinqi (macOS native port)
#
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU Affero General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU Affero General Public License for more details.
#
# You should have received a copy of the GNU Affero General Public License
# along with this program.  If not, see <https://www.gnu.org/licenses/agpl-3.0>.

"""GeZi for macOS 发布打包工具（零第三方 Python 依赖，仅使用标准库与 macOS 系统工具）。

完成以下发布门禁任务：
  1. 从 Resources/app-logo.png 生成多分辨率 AppIcon.icns；
  2. 组装标准 macOS 应用包 GeZi.app（白名单文件、剥离调试符号路径、内置 LICENSE 与 THIRD-PARTY-NOTICES）；
  3. 对 GeZi.app 进行 ad-hoc 代码签名并校验签名完整性；
  4. 生成可分发 ZIP 与 DMG 镜像、SHA256SUMS.txt 及 CycloneDX 1.5 SBOM（AGPL-3.0-or-later）；
  5. 执行隐私与敏感文件漏出审计，杜绝本地凭证或 .dSYM 混入发布包。

用法：
    python3 tools/package_release.py --out artifacts
    python3 tools/package_release.py --build --out artifacts
"""

from __future__ import annotations

import argparse
import datetime
import hashlib
import json
import os
import platform
import plistlib
import shutil
import subprocess
import sys
import tempfile
import zipfile


FORBIDDEN_NAMES = {
    "settings.json",
    "accounts.json",
    "history.json",
    "favorites.json",
    "pending.json",
    "completed.json",
    "advisor.json",
    ".master.key",
    ".env",
}

FORBIDDEN_SUFFIXES = (".dsym", ".geziresume", ".qmeta", ".partmeta", ".log")


def log(msg: str) -> None:
    print(msg, flush=True)


def run_cmd(cmd: list[str], cwd: str | None = None) -> None:
    log("$ " + " ".join(cmd))
    subprocess.run(cmd, cwd=cwd, check=True)


def sha256_of(path: str) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def read_version(repo_root: str) -> str:
    plist_path = os.path.join(repo_root, "Resources", "Info.plist")
    with open(plist_path, "rb") as f:
        data = plistlib.load(f)
    return str(data.get("CFBundleShortVersionString", "2.4.4"))


def detect_arch(explicit_arch: str | None) -> str:
    if explicit_arch:
        return explicit_arch
    m = platform.machine().lower()
    if m in ("arm64", "aarch64"):
        return "arm64"
    if m in ("x86_64", "amd64"):
        return "x64"
    return m


def generate_icns(logo_png: str, dest_icns: str) -> bool:
    if not os.path.isfile(logo_png):
        return False
    sips = shutil.which("sips")
    iconutil = shutil.which("iconutil")
    if not sips or not iconutil:
        log("WARN  缺少 sips/iconutil，跳过 AppIcon.icns 生成")
        return False

    with tempfile.TemporaryDirectory(prefix="gezi-icon-") as tmp:
        iconset = os.path.join(tmp, "AppIcon.iconset")
        os.makedirs(iconset, exist_ok=True)
        sizes = [
            (16, "icon_16x16.png"),
            (32, "icon_16x16@2x.png"),
            (32, "icon_32x32.png"),
            (64, "icon_32x32@2x.png"),
            (128, "icon_128x128.png"),
            (256, "icon_128x128@2x.png"),
            (256, "icon_256x256.png"),
            (512, "icon_256x256@2x.png"),
            (512, "icon_512x512.png"),
            (1024, "icon_512x512@2x.png"),
        ]
        for px, fname in sizes:
            out_png = os.path.join(iconset, fname)
            subprocess.run(
                [sips, "-z", str(px), str(px), logo_png, "--out", out_png],
                check=True,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
        subprocess.run([iconutil, "-c", "icns", iconset, "-o", dest_icns], check=True)
    return os.path.isfile(dest_icns)


def audit_tree_for_leaks(root_dir: str) -> None:
    for dirpath, dirnames, filenames in os.walk(root_dir):
        for d in dirnames:
            dl = d.lower()
            if dl.endswith(".dsym") or dl == ".git":
                raise RuntimeError(f"安全门禁阻断：检测到禁止目录进入发布产物 -> {os.path.join(dirpath, d)}")
        for fn in filenames:
            fl = fn.lower()
            if fl in FORBIDDEN_NAMES or fl.endswith(FORBIDDEN_SUFFIXES):
                raise RuntimeError(f"安全门禁阻断：检测到敏感或临时文件进入发布产物 -> {os.path.join(dirpath, fn)}")


def zip_directory(src_dir: str, zip_path: str) -> None:
    if os.path.exists(zip_path):
        os.remove(zip_path)
    # Use macOS ditto if available to preserve executable bits & bundle metadata cleanly
    ditto = shutil.which("ditto")
    if ditto:
        run_cmd([ditto, "-c", "-k", "--sequesterRsrc", src_dir, zip_path])
        return
    with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
        for dirpath, _, filenames in os.walk(src_dir):
            for fn in sorted(filenames):
                full = os.path.join(dirpath, fn)
                arc = os.path.relpath(full, src_dir)
                zf.write(full, arc)


def build_sbom(version: str, arch: str, binary_sha256: str) -> dict:
    return {
        "bomFormat": "CycloneDX",
        "specVersion": "1.5",
        "version": 1,
        "metadata": {
            "timestamp": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "component": {
                "type": "application",
                "name": "GeZi-downloader-macOS",
                "version": version,
                "description": "Native macOS multi-cloud downloader (Quark / UC / Aliyun / Xunlei), ported from huaotem-bot/GeZi-downloader.",
                "licenses": [
                    {
                        "license": {
                            "id": "AGPL-3.0-or-later"
                        }
                    }
                ],
                "externalReferences": [
                    {
                        "type": "vcs",
                        "url": "https://github.com/sumomoshinqi/GeZi-downloader-macOS"
                    },
                    {
                        "type": "distribution",
                        "url": "https://github.com/huaotem-bot/GeZi-downloader"
                    }
                ]
            }
        },
        "components": [
            {
                "type": "application",
                "name": f"GeZi.app ({arch})",
                "version": version,
                "licenses": [{"license": {"id": "AGPL-3.0-or-later"}}],
                "hashes": [
                    {"alg": "SHA-256", "content": binary_sha256}
                ]
            },
            {
                "type": "library",
                "name": "GeZiCore",
                "version": version,
                "licenses": [{"license": {"id": "AGPL-3.0-or-later"}}]
            },
            {
                "type": "library",
                "name": "GeZiProviders",
                "version": version,
                "licenses": [{"license": {"id": "AGPL-3.0-or-later"}}]
            },
            {
                "type": "library",
                "name": "GeZiDownloadEngine",
                "version": version,
                "licenses": [{"license": {"id": "AGPL-3.0-or-later"}}]
            }
        ]
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="Package GeZi for macOS (.app / .zip / .dmg / SBOM / SHA256)")
    parser.add_argument("--build", action="store_true", help="先执行 swift build -c release")
    parser.add_argument("--out", default="artifacts", help="输出目录（默认 artifacts）")
    parser.add_argument("--arch", default=None, help="覆盖架构标识（默认自动检测 arm64/x64）")
    parser.add_argument("--skip-dmg", action="store_true", help="跳过 .dmg 镜像制作")
    args = parser.parse_args()

    repo_root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    version = read_version(repo_root)
    arch = detect_arch(args.arch)
    out_dir = os.path.abspath(os.path.join(repo_root, args.out))
    os.makedirs(out_dir, exist_ok=True)

    if args.build:
        run_cmd(["swift", "build", "-c", "release"], cwd=repo_root)

    # Locate release binary
    bin_dir = subprocess.check_output(
        ["swift", "build", "-c", "release", "--show-bin-path"],
        cwd=repo_root,
        text=True,
    ).strip()

    gezi_bin = os.path.join(bin_dir, "GeZi")
    if not os.path.isfile(gezi_bin):
        log(f"ERROR 未找到 release 二进制: {gezi_bin}（请先运行 swift build -c release 或加上 --build）")
        return 1

    stage_root = os.path.join(out_dir, f"stage-GeZi-v{version}-macos-{arch}")
    if os.path.exists(stage_root):
        shutil.rmtree(stage_root)
    os.makedirs(stage_root, exist_ok=True)

    app_dir = os.path.join(stage_root, "GeZi.app")
    contents_dir = os.path.join(app_dir, "Contents")
    macos_dir = os.path.join(contents_dir, "MacOS")
    res_dir = os.path.join(contents_dir, "Resources")
    os.makedirs(macos_dir, exist_ok=True)
    os.makedirs(res_dir, exist_ok=True)

    # 1. Copy executable and strip local debug symbols
    dst_bin = os.path.join(macos_dir, "GeZi")
    shutil.copy2(gezi_bin, dst_bin)
    os.chmod(dst_bin, 0o755)
    strip_tool = shutil.which("strip")
    if strip_tool:
        subprocess.run([strip_tool, "-x", dst_bin], check=False)

    # 2. Copy Info.plist and validate
    info_plist_src = os.path.join(repo_root, "Resources", "Info.plist")
    info_plist_dst = os.path.join(contents_dir, "Info.plist")
    shutil.copy2(info_plist_src, info_plist_dst)
    plutil = shutil.which("plutil")
    if plutil:
        run_cmd([plutil, "-lint", info_plist_dst])

    # 3. Copy app resources directly into Contents/Resources (and bundle copy if present)
    logo_src = os.path.join(repo_root, "Resources", "app-logo.png")
    if os.path.isfile(logo_src):
        shutil.copy2(logo_src, os.path.join(res_dir, "app-logo.png"))
        icns_dst = os.path.join(res_dir, "AppIcon.icns")
        if generate_icns(logo_src, icns_dst):
            log("OK    已生成多分辨率 AppIcon.icns")

    license_src = os.path.join(repo_root, "LICENSE")
    notices_src = os.path.join(repo_root, "THIRD-PARTY-NOTICES.md")
    if not os.path.isfile(license_src) or not os.path.isfile(notices_src):
        log("ERROR 缺少 LICENSE 或 THIRD-PARTY-NOTICES.md，拒绝打包（AGPL-3.0 合规门禁）")
        return 1

    shutil.copy2(license_src, os.path.join(res_dir, "LICENSE.txt"))
    shutil.copy2(notices_src, os.path.join(res_dir, "THIRD-PARTY-NOTICES.txt"))

    swiftpm_bundle = os.path.join(bin_dir, "GeZi_GeZiApp.bundle")
    if os.path.isdir(swiftpm_bundle):
        shutil.copytree(swiftpm_bundle, os.path.join(res_dir, "GeZi_GeZiApp.bundle"))

    # Copy compliance docs next to GeZi.app in release archive
    for doc_name in ("LICENSE", "THIRD-PARTY-NOTICES.md", "README.md"):
        src_doc = os.path.join(repo_root, doc_name)
        if os.path.isfile(src_doc):
            shutil.copy2(src_doc, os.path.join(stage_root, doc_name))

    # 4. Security & leak audit BEFORE signing and archiving
    audit_tree_for_leaks(stage_root)
    log("OK    敏感文件与调试符号隐私审计通过")

    # 5. Ad-hoc codesign GeZi.app so Apple Silicon macOS runs cleanly without linker signature errors
    codesign = shutil.which("codesign")
    if codesign:
        run_cmd([codesign, "--force", "--deep", "--sign", "-", app_dir])
        run_cmd([codesign, "--verify", "--deep", "--strict", app_dir])
        log("OK    GeZi.app ad-hoc 代码签名与校验通过")

    # 6. Copy standalone GeZi.app into out_dir for local inspection
    out_app = os.path.join(out_dir, "GeZi.app")
    if os.path.exists(out_app):
        shutil.rmtree(out_app)
    shutil.copytree(app_dir, out_app, symlinks=True)

    # 7. Package .zip
    zip_name = f"GeZi-v{version}-macos-{arch}.zip"
    zip_path = os.path.join(out_dir, zip_name)
    zip_directory(stage_root, zip_path)
    zip_sha = sha256_of(zip_path)
    with open(zip_path + ".sha256", "w", encoding="utf-8") as f:
        f.write(f"{zip_sha}  {zip_name}\n")
    log(f"OK    已生成 {zip_name} ({os.path.getsize(zip_path) / (1024 * 1024):.2f} MB)")

    deliverables: list[tuple[str, str]] = [(zip_name, zip_sha)]

    # 8. Package .dmg via hdiutil (if available and not skipped)
    hdiutil = shutil.which("hdiutil")
    if hdiutil and not args.skip_dmg:
        dmg_name = f"GeZi-v{version}-macos-{arch}.dmg"
        dmg_path = os.path.join(out_dir, dmg_name)
        if os.path.exists(dmg_path):
            os.remove(dmg_path)
        with tempfile.TemporaryDirectory(prefix="gezi-dmg-") as dmg_stage:
            shutil.copytree(app_dir, os.path.join(dmg_stage, "GeZi.app"), symlinks=True)
            os.symlink("/Applications", os.path.join(dmg_stage, "Applications"))
            shutil.copy2(license_src, os.path.join(dmg_stage, "LICENSE"))
            shutil.copy2(notices_src, os.path.join(dmg_stage, "THIRD-PARTY-NOTICES.md"))
            run_cmd([
                hdiutil, "create",
                "-volname", f"GeZi {version}",
                "-srcfolder", dmg_stage,
                "-ov", "-format", "UDZO",
                dmg_path,
            ])
        dmg_sha = sha256_of(dmg_path)
        with open(dmg_path + ".sha256", "w", encoding="utf-8") as f:
            f.write(f"{dmg_sha}  {dmg_name}\n")
        deliverables.append((dmg_name, dmg_sha))
        log(f"OK    已生成 {dmg_name} ({os.path.getsize(dmg_path) / (1024 * 1024):.2f} MB)")

    # 9. Generate CycloneDX 1.5 SBOM with AGPL-3.0-or-later
    bin_sha = sha256_of(dst_bin)
    sbom = build_sbom(version=version, arch=arch, binary_sha256=bin_sha)
    sbom_path = os.path.join(out_dir, "sbom.json")
    with open(sbom_path, "w", encoding="utf-8") as f:
        json.dump(sbom, f, indent=2, ensure_ascii=False)
        f.write("\n")
    deliverables.append(("sbom.json", sha256_of(sbom_path)))

    # 10. Write SHA256SUMS.txt
    sums_path = os.path.join(out_dir, "SHA256SUMS.txt")
    with open(sums_path, "w", encoding="utf-8") as f:
        for fname, digest in deliverables:
            f.write(f"{digest}  {fname}\n")

    shutil.rmtree(stage_root, ignore_errors=True)
    log(f"DONE  发布产物已输出至: {out_dir}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
