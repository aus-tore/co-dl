#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""CO-DL 直链解析器：GitHub 仓库 latest release 资产筛选 + 镜像多源生成。

输出 JSON，供 SKILL.md 工作流调用。
用法:
  python resolve.py --repo notepad-plus-plus/notepad-plus-plus --arch x64
  python resolve.py --repo microsoft/vscode --arch x64 --portable
  python resolve.py --repo <owner>/<repo> --version v1.2.3 --arch arm64
"""
import argparse, json, re, sys
try:
    import requests
except ImportError:
    sys.stderr.write("缺少依赖 requests，请先 pip install requests\n")
    sys.exit(2)
try:
    import truststore
    truststore.inject_into_ssl()
except Exception:
    pass

API = "https://api.github.com/repos/{repo}/releases/{tag}"

# ---- 镜像加速前缀（仅对 github.com 资产生效）----
GITHUB_MIRROR_PREFIXES = [
    "",                                          # 官方原始源（优先）
    "https://gh-proxy.com/",
    "https://ghproxy.net/",
    "https://mirror.ghproxy.com/",
    "https://gh.api.99988866.xyz/",
]

# ---- 架构标识 ----
ARCH_TOKENS = {
    "x64":   ["x64", "x86_64", "win64", "amd64", "64-bit", "64bit", "x86-64"],
    "arm64": ["arm64", "aarch64", "arm_64"],
    "x86":   ["win32", "32-bit", "32bit", "i386", "i686"],  # 注意 x86 单独判断，避免和 x86_64 混淆
}
# 包类型偏好得分
PKG_SCORE = {".exe": 40, ".msi": 35, ".msix": 30, ".appx": 28,
             ".zip": 25, ".7z": 22, ".rar": 20}
# 排除：非 Windows 平台 / 源码 / 调试符号
EXCLUDE_WIN = ["mac", "darwin", "osx", "macos", "linux", "ubuntu", "debian",
               "alpine", "rhel", "centos", "fedora", "suse", "archlinux",
               "openbsd", "netbsd", "freebsd", "sunos", "solaris", "android",
               "ios", ".rpm", ".deb", ".dmg", ".pkg"]
EXCLUDE_SRC = ["source", "src.tar", "src.zip", "debug", "symbols", ".pdb",
               "sources", "checksums", ".sha256", ".md5", ".sig"]
# 测试版标识（默认排除）
PRERELEASE = ["alpha", "beta", "rc", "preview", "nightly", "snapshot", "-dev",
              ".dev", "canary", "insider"]


def arch_hit(name: str, arch: str) -> int:
    """返回架构匹配得分：严格=100，通用包=50，降级兼容=20，不匹配=-1000"""
    n = name.lower()
    # x86 精确判断：先排除 x86_64 / x64 场景
    has_x64 = any(t in n for t in ["x64", "x86_64", "win64", "amd64", "64-bit", "64bit"])
    has_arm64 = any(t in n for t in ["arm64", "aarch64"])
    has_x86 = ("win32" in n or "32-bit" in n or "32bit" in n or
               re.search(r"(?<!_)x86(?!_64|-64)", n) is not None)
    if arch == "x64":
        if has_x64:
            return 100
        if has_arm64:
            return -1000
        if has_x86:
            return 20  # x64 兼容 x86
        return 50      # 通用包（无架构词）
    if arch == "arm64":
        if has_arm64:
            return 100
        if has_x64:
            return 30  # Win11 ARM64 可模拟 x64
        if has_x86:
            return 10
        return 50
    # x86
    if has_x86 and not has_x64:
        return 100
    if has_x64 or has_arm64:
        return -1000
    return 50


def pkg_score(name: str) -> int:
    n = name.lower()
    for ext, s in PKG_SCORE.items():
        if n.endswith(ext):
            return s
    return 5


def score_asset(asset: dict, arch: str, portable: bool, want_pre: bool) -> int:
    name = asset.get("name", "")
    n = name.lower()
    # 排除非 Windows
    if any(k in n for k in EXCLUDE_WIN):
        return -9999
    # 排除源码/校验文件
    if any(k in n for k in EXCLUDE_SRC):
        return -9999
    # 测试版
    is_pre = any(k in n for k in PRERELEASE)
    if is_pre and not want_pre:
        return -9999
    s = arch_hit(name, arch)
    if s < 0:
        return -9999
    s += pkg_score(name)
    is_portable = ("portable" in n or "minimalist" in n or "绿色" in name or
                   "免安装" in name or re.search(r"\.(zip|7z|rar)$", n))
    if portable:
        s += 60 if is_portable else -40
    else:
        s -= 30 if is_portable else 0
    # 轻微偏好 download_count 高的（官方通常更高）
    s += min(asset.get("download_count", 0) // 1000, 10)
    return s


def build_mirrors(url: str) -> list:
    """对 github release 资产生成多源候选列表"""
    if "github.com/" in url and "/releases/download/" in url:
        return [(p + url) if p else url for p in GITHUB_MIRROR_PREFIXES]
    # raw.githubusercontent 也可加 gh-proxy
    if "raw.githubusercontent.com/" in url:
        return [url, "https://gh-proxy.com/" + url,
                "https://ghproxy.net/" + url]
    return [url]


def _get(url: str, timeout: int = 30) -> requests.Response:
    return requests.get(url, timeout=timeout,
                        headers={"User-Agent": "co-dl-resolver",
                                 "Accept": "application/vnd.github+json"})


def fetch_release(repo: str, tag: str, timeout: int = 30) -> dict:
    t = tag if tag and tag != "latest" else "latest"
    r = _get(API.format(repo=repo, tag=t), timeout)
    if r.status_code != 200:
        raise RuntimeError(f"GitHub API HTTP {r.status_code}: {r.text[:200]}")
    return r.json()


def fetch_best_release(repo: str, version: str = None, timeout: int = 30) -> dict:
    """取最新 release；若指定版本直取。latest 无资产时回退遍历最近 release。"""
    if version and version != "latest":
        return fetch_release(repo, version, timeout)
    rel = fetch_release(repo, "latest", timeout)
    if rel.get("assets"):
        return rel
    # latest 无资产（如 VSCode 把构建产物放官网）：遍历最近 10 个 release 找第一个有资产的
    r = _get(f"https://api.github.com/repos/{repo}/releases?per_page=10", timeout)
    if r.status_code == 200:
        for item in r.json():
            if item.get("assets"):
                return item
    return rel


def main():
    ap = argparse.ArgumentParser(description="CO-DL GitHub release 直链解析")
    ap.add_argument("--repo", required=True, help="owner/repo")
    ap.add_argument("--arch", default="x64", choices=["x64", "arm64", "x86"])
    ap.add_argument("--portable", action="store_true", help="偏好便携版")
    ap.add_argument("--want-prerelease", action="store_true", help="允许测试版")
    ap.add_argument("--version", default=None, help="指定 tag（默认 latest）")
    ap.add_argument("--contains", default=None, help="文件名需包含的关键词")
    args = ap.parse_args()

    try:
        rel = fetch_best_release(args.repo, args.version)
    except Exception as e:
        print(json.dumps({"error": str(e), "repo": args.repo,
                          "fallback": f"https://github.com/{args.repo}/releases"},
                         ensure_ascii=False))
        sys.exit(1)

    assets = rel.get("assets", [])
    scored = []
    for a in assets:
        name = a.get("name", "")
        if args.contains and args.contains.lower() not in name.lower():
            continue
        s = score_asset(a, args.arch, args.portable, args.want_prerelease)
        scored.append((s, a))
    scored.sort(key=lambda x: x[0], reverse=True)

    candidates = [{"score": s, "name": a.get("name"), "size": a.get("size"),
                   "url": a.get("browser_download_url"),
                   "download_count": a.get("download_count")}
                  for s, a in scored if s > 0]

    result = {
        "repo": args.repo,
        "tag": rel.get("tag_name"),
        "name": rel.get("name"),
        "prerelease": rel.get("prerelease"),
        "arch": args.arch,
        "portable": args.portable,
        "asset_count": len(assets),
        "candidates": candidates[:10],
        "selected": None,
        "mirrors": [],
    }
    if candidates:
        best = candidates[0]
        result["selected"] = {"name": best["name"], "size": best["size"],
                              "url": best["url"]}
        result["mirrors"] = build_mirrors(best["url"])
    print(json.dumps(result, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
