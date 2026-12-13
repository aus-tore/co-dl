"""CO-DL 解压工具：把绿色压缩包解压到目标目录。

支持格式：
  - .zip  : 用 Python 内置 zipfile，零外部依赖，自动解压
  - .7z/.rar : 检测系统已安装的 7-Zip / WinRAR，有则调用；无则返回 need_manual

输出单行 JSON（与 co_dl.py 风格一致），方便 Skill 解析：
  {"type":"done","path":"...","method":"zipfile"}
  {"type":"need_manual","ext":".7z","reason":"...","suggest_dest":"..."}   退出码 2
  {"type":"error","message":"..."}                                          退出码 1

用法：
  python extract.py --src "<压缩包>" --dest "<目标目录>" [--force]
"""
import argparse
import json
import os
import shutil
import subprocess
import sys
import zipfile


def _emit(obj):
    print(json.dumps(obj, ensure_ascii=False))


def _find_tool():
    """在 PATH 和常见安装路径里找 7z / WinRAR。"""
    for name in ("7z", "7za", "WinRAR", "rar"):
        p = shutil.which(name)
        if p:
            return p
    candidates = [
        r"C:\Program Files\7-Zip\7z.exe",
        r"C:\Program Files (x86)\7-Zip\7z.exe",
        r"C:\Program Files\WinRAR\WinRAR.exe",
        r"C:\Program Files (x86)\WinRAR\WinRAR.exe",
    ]
    for c in candidates:
        if os.path.exists(c):
            return c
    return None


def _ensure_dest(dest, force):
    if os.path.exists(dest):
        if not os.path.isdir(dest):
            _emit({"type": "error", "message": f"目标路径不是目录: {dest}"})
            sys.exit(1)
        if os.listdir(dest) and not force:
            _emit({"type": "error",
                   "message": f"目标目录非空，加 --force 可覆盖: {dest}"})
            sys.exit(1)
    else:
        os.makedirs(dest, exist_ok=True)


def _extract_zip(src, dest):
    try:
        with zipfile.ZipFile(src) as z:
            z.extractall(dest)
        _emit({"type": "done", "path": dest, "method": "zipfile"})
        sys.exit(0)
    except Exception as e:  # noqa: BLE001
        _emit({"type": "error", "message": f"zip 解压失败: {e}"})
        sys.exit(1)


def _extract_7z_rar(src, dest, ext):
    tool = _find_tool()
    if not tool:
        _emit({"type": "need_manual",
               "ext": ext,
               "reason": "系统未安装 7-Zip 或 WinRAR，无法自动解压",
               "suggest_dest": dest})
        sys.exit(2)
    tool_name = os.path.basename(tool).lower()
    try:
        if "winrar" in tool_name or tool_name == "rar":
            # WinRAR/rar: x <src> <dest>\ -y （目标路径需以反斜杠结尾）
            target = dest if dest.endswith("\\") else dest + "\\"
            cmd = [tool, "x", "-y", src, target]
        else:
            # 7z/7za: x <src> -o<dest> -y
            cmd = [tool, "x", src, f"-o{dest}", "-y"]
        r = subprocess.run(cmd, capture_output=True, text=True)
        if r.returncode != 0:
            _emit({"type": "error",
                   "message": f"{tool} 解压失败 rc={r.returncode}: {(r.stderr or r.stdout)[:300]}"})
            sys.exit(1)
        _emit({"type": "done", "path": dest, "method": os.path.basename(tool)})
        sys.exit(0)
    except Exception as e:  # noqa: BLE001
        _emit({"type": "error", "message": f"调用 {tool} 失败: {e}"})
        sys.exit(1)


def main():
    ap = argparse.ArgumentParser(description="CO-DL 绿色压缩包解压工具")
    ap.add_argument("--src", required=True, help="压缩包路径")
    ap.add_argument("--dest", required=True, help="解压目标目录")
    ap.add_argument("--force", action="store_true",
                    help="目标目录非空时仍覆盖解压")
    args = ap.parse_args()

    src = os.path.abspath(args.src)
    dest = os.path.abspath(args.dest)
    if not os.path.isfile(src):
        _emit({"type": "error", "message": f"源文件不存在: {src}"})
        sys.exit(1)

    ext = os.path.splitext(src)[1].lower()
    if ext not in (".zip", ".7z", ".rar"):
        _emit({"type": "error", "message": f"不支持的压缩格式: {ext}"})
        sys.exit(1)

    _ensure_dest(dest, args.force)

    if ext == ".zip":
        _extract_zip(src, dest)
    else:
        _extract_7z_rar(src, dest, ext)


if __name__ == "__main__":
    main()
