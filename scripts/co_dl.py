#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
CO-DL downloader CLI —— Convenient Official Downloader
多线程 HTTP Range 分片下载引擎，支持断点续传、失败重试。

供 co-dl Skill 调用，也可独立命令行使用。仅依赖 requests。

用法:
  python co_dl.py --url https://example.com/file.exe --out D:\\Downloads --threads 8 --json
  python co_dl.py -u <url> -o <dir-or-fullpath> [-n name] [-t 8] [-r 3] [--json]

退出码: 0 成功, 1 失败, 2 依赖缺失/参数错误
"""
from __future__ import annotations
import argparse
import json
import os
import re
import sys
import time
import threading
from urllib.parse import urlparse, unquote

try:
    import requests
except ImportError:
    sys.stderr.write("ERROR: requests 未安装。请运行: pip install requests\n")
    sys.exit(2)

DEFAULT_THREADS = 8
DEFAULT_RETRIES = 3
DEFAULT_TIMEOUT = 30
CHUNK_IO = 64 * 1024  # 64KB 读写块

USER_AGENT = ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
              "AppleWebKit/537.36 (KHTML, like Gecko) "
              "Chrome/124.0 Safari/537.36")


# ---------------- 输出辅助 ----------------
def emit(obj, json_mode: bool):
    if json_mode:
        sys.stdout.write(json.dumps(obj, ensure_ascii=False) + "\n")
        sys.stdout.flush()


def human_size(n: float) -> str:
    for unit in ("B", "KB", "MB", "GB", "TB"):
        if n < 1024:
            return f"{n:.1f}{unit}"
        n /= 1024
    return f"{n:.1f}PB"


_VERIFY = True
_ts_injected = False


def _inject_system_certs():
    """优先复用操作系统证书存储，兼容代理/杀毒的 HTTPS 中间人根证书。"""
    global _ts_injected
    if _ts_injected:
        return
    try:
        import truststore
        truststore.inject_into_ssl()
    except Exception:
        pass
    _ts_injected = True


def make_session() -> requests.Session:
    _inject_system_certs()
    s = requests.Session()
    s.headers.update({"User-Agent": USER_AGENT})
    s.verify = _VERIFY
    if not _VERIFY:
        try:
            import urllib3
            urllib3.disable_warnings(urllib3.exceptions.InsecureRequestWarning)
        except Exception:
            pass
    return s


# ---------------- 文件名 / 大小探测 ----------------
def resolve_filename(url: str, session: requests.Session, name: str | None) -> str:
    if name:
        return name
    # 1) Content-Disposition
    try:
        r = session.head(url, allow_redirects=True, timeout=15)
        cd = r.headers.get("Content-Disposition", "")
        if "filename" in cd:
            m = re.search(r"filename\*?=(?:UTF-8''|\"?)([^\";'\n]+)", cd, re.I)
            if m:
                fn = unquote(m.group(1).strip().strip('"'))
                if fn:
                    return os.path.basename(fn)
    except Exception:
        pass
    # 2) URL 路径
    try:
        base = os.path.basename(unquote(urlparse(url).path))
        if base and "." in base:
            return base
    except Exception:
        pass
    return "download.bin"


def probe(url: str, session: requests.Session):
    """返回 (total_bytes, accept_range, reachable)。
    accept_range 仅当服务器真实返回 206 时为 True；
    reachable 表示服务器是否连通（用于多源切换时跳过不可达源）。"""
    total = 0
    reachable = False
    try:
        r = session.head(url, allow_redirects=True, timeout=15)
        if r.status_code in (200, 206):
            reachable = True
            cl = r.headers.get("Content-Length")
            if cl:
                total = int(cl)
    except Exception:
        pass
    # 用真实 GET Range 验证是否支持分片（最可靠）
    accept_range = False
    try:
        r = session.get(url, headers={"Range": "bytes=0-0"},
                         stream=True, timeout=15, allow_redirects=True)
        if r.status_code == 206:
            reachable = True
            accept_range = True
            if total == 0:
                cr = r.headers.get("Content-Range", "")
                m = re.search(r"/(\d+)$", cr)
                if m:
                    total = int(m.group(1))
        elif r.status_code == 200:
            reachable = True
        r.close()
    except Exception:
        pass
    return total, accept_range, reachable


# ---------------- 核心：分片断点续传下载 ----------------
def _save_meta(meta_path: str, meta: dict, lock: threading.Lock):
    with lock:
        try:
            tmp = meta_path + ".tmp"
            with open(tmp, "w", encoding="utf-8") as f:
                json.dump(meta, f)
            os.replace(tmp, meta_path)
        except Exception:
            pass


def _load_meta(meta_path: str, total: int) -> list | None:
    """若存在且 total 匹配，返回 chunks 列表；否则 None。"""
    try:
        with open(meta_path, "r", encoding="utf-8") as f:
            meta = json.load(f)
        if meta.get("total") == total and isinstance(meta.get("chunks"), list):
            return meta["chunks"]
    except Exception:
        pass
    return None


def _download_one_range(url: str, session: requests.Session, start: int, end: int,
                        fp, retries: int, stop_evt: threading.Event,
                        on_bytes) -> str:
    """下载 [start, end] 字节区间，写入 fp（fp 已 seek 到 start）。
    返回状态: 'ok' 完整 / 'no_range' 服务器忽略了 Range（应回退单线程）/ 'fail' 失败。"""
    pos = start
    attempt = 0
    while pos <= end and not stop_evt.is_set():
        headers = {"Range": f"bytes={pos}-{end}"}
        try:
            r = session.get(url, headers=headers, stream=True,
                            timeout=DEFAULT_TIMEOUT, allow_redirects=True)
            # 多线程分片严格要求 206；返回 200 说明服务器忽略了 Range，不能分片
            if r.status_code == 200:
                r.close()
                return "no_range"
            if r.status_code != 206:
                r.close()
                attempt += 1
                if attempt > retries:
                    return "fail"
                time.sleep(min(2 ** attempt, 10))
                continue
            got_any = False
            for chunk in r.iter_content(chunk_size=CHUNK_IO):
                if stop_evt.is_set():
                    r.close()
                    return "fail"
                if chunk:
                    fp.write(chunk)
                    pos += len(chunk)
                    got_any = True
                    on_bytes(len(chunk))
            r.close()
            if pos > end:
                return "ok"
            if not got_any:
                # 服务器没返回数据但也没报错，防止死循环
                attempt += 1
                if attempt > retries:
                    return "fail"
                time.sleep(min(2 ** attempt, 10))
        except Exception:
            attempt += 1
            if attempt > retries:
                return "fail"
            time.sleep(min(2 ** attempt, 10))
    return "ok" if pos > end else "fail"


def _download_one(url: str, session: requests.Session, out_path: str, threads: int,
                  retries: int, json_mode: bool) -> tuple[bool, str]:
    """单源下载。返回 (success, message)；message=="__skip__" 表示该源不可达，需切换下一个。"""
    total, accept_range, reachable = probe(url, session)
    if not reachable:
        return False, "__skip__"

    if total <= 0 or not accept_range:
        emit({"type": "start", "file_name": os.path.basename(out_path),
              "total_bytes": total, "resume": False, "mode": "stream"}, json_mode)
        # 未知大小或服务器不支持 Range：单线程流式下载
        return _download_stream(url, session, out_path, json_mode)

    # 多线程分片
    tmp_path = out_path + ".tmp"
    meta_path = out_path + ".tmp.meta"

    # 加载或生成分片计划
    chunks = _load_meta(meta_path, total)
    resumed = False
    if chunks is None:
        n = max(1, min(threads, total // (1024 * 1024) + 1))  # 每片至少约 1MB
        n = min(n, threads)
        base = total // n
        chunks = []
        for i in range(n):
            s = i * base
            e = (s + base - 1) if i < n - 1 else (total - 1)
            chunks.append({"start": s, "end": e, "downloaded": 0})
    else:
        resumed = True

    emit({"type": "start", "file_name": os.path.basename(out_path),
          "total_bytes": total, "threads": len(chunks), "resume": resumed}, json_mode)

    os.makedirs(os.path.dirname(out_path) or ".", exist_ok=True)
    # 预分配临时文件：resume 时若 tmp 已存在且大小正确，保留已下载数据，绝不清空
    if not resumed or not os.path.exists(tmp_path) or os.path.getsize(tmp_path) != total:
        with open(tmp_path, "wb") as f:
            f.truncate(total)

    meta = {"total": total, "chunks": chunks}
    meta_lock = threading.Lock()
    _save_meta(meta_path, meta, meta_lock)  # 立即持久化断点记录，防止启动即被杀丢失进度
    stop_evt = threading.Event()
    completed_lock = threading.Lock()
    completed = [0]
    failed = [False]

    def on_chunk_bytes(idx: int, nbytes: int):
        with meta_lock:
            chunks[idx]["downloaded"] += nbytes
        with completed_lock:
            completed[0] += nbytes

    # 进度监控线程
    def monitor():
        last = 0
        last_t = time.time()
        while not stop_evt.is_set():
            time.sleep(0.5)
            with completed_lock:
                cur = completed[0]
            now = time.time()
            dt = now - last_t
            speed = (cur - last) / dt if dt > 0 else 0
            last, last_t = cur, now
            emit({"type": "progress", "downloaded": cur, "total": total,
                  "speed": speed, "percent": (cur / total * 100) if total else 0},
                 json_mode)
            if not json_mode:
                bar = int(cur / total * 30) if total else 0
                sys.stdout.write(f"\r[{'#'*bar}{'.'*(30-bar)}] "
                                 f"{human_size(cur)}/{human_size(total)} "
                                 f"@ {human_size(speed)}/s   ")
                sys.stdout.flush()
            # 定期持久化 meta（断点续传）
            _save_meta(meta_path, meta, meta_lock)

    mon = threading.Thread(target=monitor, daemon=True)
    mon.start()

    # 工作线程
    range_unsupported = [False]

    def worker(idx: int):
        c = chunks[idx]
        s = c["start"]
        e = c["end"]
        already = c.get("downloaded", 0)
        start_pos = s + already
        if start_pos > e:
            return  # 该分片已完成
        try:
            with open(tmp_path, "r+b") as fp:
                fp.seek(start_pos)
                status = _download_one_range(url, session, start_pos, e, fp,
                                             retries, stop_evt,
                                             lambda nb, i=idx: on_chunk_bytes(i, nb))
            if status == "no_range":
                with meta_lock:
                    range_unsupported[0] = True
                    failed[0] = True
                stop_evt.set()
            elif status == "fail" and not stop_evt.is_set():
                with meta_lock:
                    failed[0] = True
        except Exception:
            with meta_lock:
                failed[0] = True

    threads_list = []
    for i in range(len(chunks)):
        # 只启动未完成的分片
        if chunks[i].get("downloaded", 0) > chunks[i]["end"] - chunks[i]["start"]:
            continue
        t = threading.Thread(target=worker, args=(i,), daemon=True)
        t.start()
        threads_list.append(t)
    for t in threads_list:
        t.join()

    stop_evt.set()
    mon.join(timeout=2)
    _save_meta(meta_path, meta, meta_lock)

    if not json_mode:
        sys.stdout.write("\n")
        sys.stdout.flush()

    if failed[0]:
        if range_unsupported[0]:
            # 服务器实际不支持 Range：清理分片残留，回退单线程流式下载
            emit({"type": "info", "message": "服务器不支持 Range 分片，回退单线程下载"}, json_mode)
            for p in (tmp_path, meta_path):
                try:
                    os.remove(p)
                except OSError:
                    pass
            return _download_stream(url, session, out_path, json_mode)
        emit({"type": "error", "message": "部分分片下载失败，已保留断点可重试"}, json_mode)
        return False, "部分分片下载失败"

    # 校验完整性
    actual = os.path.getsize(tmp_path)
    if actual != total:
        emit({"type": "error",
              "message": f"文件大小不匹配: 期望 {total}, 实际 {actual}"}, json_mode)
        return False, "文件大小不匹配"

    os.replace(tmp_path, out_path)
    try:
        os.remove(meta_path)
    except OSError:
        pass
    emit({"type": "done", "path": out_path, "size": total}, json_mode)
    return True, "下载完成"


def _download_stream(url: str, session: requests.Session, out_path: str,
                     json_mode: bool) -> tuple[bool, str]:
    """单线程流式下载（服务器不支持 Range 或未知大小时）。"""
    os.makedirs(os.path.dirname(out_path) or ".", exist_ok=True)
    tmp = out_path + ".tmp"
    downloaded = 0
    try:
        r = session.get(url, stream=True, timeout=DEFAULT_TIMEOUT, allow_redirects=True)
        if r.status_code != 200:
            emit({"type": "error", "message": f"HTTP {r.status_code}"}, json_mode)
            return False, f"HTTP {r.status_code}"
        total = int(r.headers.get("Content-Length", 0))
        with open(tmp, "wb") as f:
            last_t = time.time()
            last_b = 0
            for chunk in r.iter_content(chunk_size=CHUNK_IO):
                if chunk:
                    f.write(chunk)
                    downloaded += len(chunk)
                    now = time.time()
                    if now - last_t >= 0.5:
                        speed = (downloaded - last_b) / (now - last_t)
                        emit({"type": "progress", "downloaded": downloaded,
                              "total": total, "speed": speed,
                              "percent": (downloaded / total * 100) if total else 0},
                             json_mode)
                        last_t, last_b = now, downloaded
        os.replace(tmp, out_path)
        emit({"type": "done", "path": out_path, "size": downloaded}, json_mode)
        return True, "下载完成"
    except Exception as e:
        emit({"type": "error", "message": str(e)}, json_mode)
        return False, str(e)


def download(urls, out_path: str, threads: int, retries: int,
             json_mode: bool) -> tuple[bool, str]:
    """多源入口：按序尝试候选 URL，第一个可达且下载成功即返回；
    源不可达则自动切换下一个；源可达但下载失败则保留断点、不再换源。"""
    if isinstance(urls, str):
        urls = [urls]
    urls = [u for u in urls if u]
    if not urls:
        emit({"type": "error", "message": "未提供任何下载链接"}, json_mode)
        return False, "未提供下载链接"
    session = make_session()
    for idx, url in enumerate(urls):
        if idx > 0:
            emit({"type": "info",
                  "message": f"切换候选源 {idx + 1}/{len(urls)}: {url}"}, json_mode)
        ok, msg = _download_one(url, session, out_path, threads, retries, json_mode)
        if ok:
            return True, msg
        if msg == "__skip__":
            continue  # 该源不可达，试下一个
        # 源可达但下载失败：保留断点供重试，不换源（换源会丢失已下载进度）
        return False, msg
    emit({"type": "error", "message": "所有候选源均不可达，请检查网络或更换源"}, json_mode)
    return False, "所有候选源均不可达"


# ---------------- CLI ----------------
def main():
    ap = argparse.ArgumentParser(description="CO-DL 多线程下载器")
    ap.add_argument("-u", "--url", action="append", required=True,
                    help="下载链接，可多次指定或逗号分隔多个候选源（按序自动切换）")
    ap.add_argument("-o", "--out", default=".",
                    help="保存目录 或 完整文件路径 (默认当前目录)")
    ap.add_argument("-n", "--name", default=None, help="自定义文件名")
    ap.add_argument("-t", "--threads", type=int, default=DEFAULT_THREADS,
                    help=f"线程数 (默认 {DEFAULT_THREADS})")
    ap.add_argument("-r", "--retries", type=int, default=DEFAULT_RETRIES,
                    help=f"失败重试次数 (默认 {DEFAULT_RETRIES})")
    ap.add_argument("--json", action="store_true", help="以 JSON lines 输出进度")
    ap.add_argument("--insecure", action="store_true",
                    help="禁用 SSL 证书验证（仅用于自签证书环境，不安全）")
    args = ap.parse_args()

    global _VERIFY
    _VERIFY = not args.insecure
    session = make_session()
    urls = []
    for u in args.url:
        urls.extend(x.strip() for x in str(u).split(",") if x.strip())
    if not urls:
        print("[FAIL] 未提供有效下载链接", file=sys.stderr)
        sys.exit(2)
    name = resolve_filename(urls[0], session, args.name)

    # 判定 out 是目录还是完整路径
    if os.path.isdir(args.out) or args.out.endswith(os.sep) or "." not in os.path.basename(args.out):
        out_path = os.path.join(args.out, name)
    else:
        out_path = args.out
    out_path = os.path.abspath(out_path)

    # 已存在且完整（无 .tmp）→ 跳过
    if os.path.exists(out_path) and not os.path.exists(out_path + ".tmp"):
        sz = os.path.getsize(out_path)
        emit({"type": "done", "path": out_path, "size": sz, "skipped": True}, args.json)
        if not args.json:
            print(f"文件已存在，跳过: {out_path} ({human_size(sz)})")
        sys.exit(0)

    ok, msg = download(urls, out_path, args.threads, args.retries, args.json)
    if not args.json:
        print(f"[{'OK' if ok else 'FAIL'}] {msg} -> {out_path}")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
