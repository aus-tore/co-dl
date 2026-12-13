# CO-DL 评测测试用例集

> 记录已验证用例与回归清单，用于 Skill 迭代时回归。所有用例在 Windows 11 / Python 3.14 / 开加速器网络环境下实测。

## 目录
- 测试环境
- 一、已验证用例（实测通过）
- 二、回归用例清单（每次迭代跑）
- 三、边界与安全用例（预期行为）
- 四、已知降级场景（设计如此，非 bug）

## 测试环境
- OS：Windows 11 build 26300，arch x64
- Python：`D:\Python3.14\python.exe`（requests 2.34.2、truststore 已装）
- 磁盘：D 盘存在，便携软件根目录 `D:\PortableSoft`
- 网络：存在 HTTPS 中间人（已用 truststore 注入系统证书解决）；github.com 间歇性超时，7-zip.org 不可达；gh-proxy.com 可达且支持 Range

---

## 一、已验证用例（实测通过）

### 1. 下载器基础功能
| 用例 | 输入 | 预期 | 实测结果 |
|------|------|------|----------|
| 单线程回退 | cloudflare `__down?bytes=5242880`（不支持 Range） | 自动回退单线程，文件 5MB 完整 | ✅ size 精确，`mode:stream` |
| 多线程分片 | github npp portable x64 zip（支持 Range） | 多线程下载，size 与官方一致 | ✅ `threads:4`，size 8369720 |
| 文件已存在跳过 | 目标文件已存在且无 .tmp | 输出 `skipped:true`，退出 0 | ✅ |
| SSL 系统证书 | HTTPS 中间人环境 | 不报 CERTIFICATE_VERIFY_FAILED | ✅ truststore 注入生效 |

### 2. 断点续传（确定性测试 test_resume.py）
- 构造已下载 40% 的 `.tmp` + `.tmp.meta`，运行下载器恢复
- 预期：`resume:true`，仅下载剩余 60%，最终文件 SHA256 与完整文件一致
- 实测：**MATCH**（`cbcefa34677e10fe...`）✅
- 过程中发现并修复 bug：resume 时 `open(tmp,"wb")` 会清空已下载数据 → 已修复为保留

### 3. 多镜像源自动切换
| 用例 | 输入 | 预期 | 实测 |
|------|------|------|------|
| 首源不可达 | `--url http://127.0.0.1:1/nope.zip --url <gh-proxy 直链>` | 跳过首源，输出「切换候选源 2/2」，用第二源下载成功 | ✅ size 8369720 |
| 多源列表 | resolve 生成的 5 个 mirrors | 从官方源开始探测，不可达自动切换 | ✅ 端到端下载成功 |

### 4. resolve.py 直链解析
| 用例 | 输入 | 预期 | 实测 |
|------|------|------|------|
| 默认偏好 | `--repo notepad-plus-plus/notepad-plus-plus --arch x64` | 选安装版 x64 exe（得分最高） | ✅ `npp.8.9.9.1.Installer.x64.exe` score 150 |
| 便携版偏好 | 同上加 `--portable` | 选 portable x64 zip | ✅ `npp.8.9.9.1.portable.x64.zip` |
| ARM64 匹配 | `--repo PowerShell/PowerShell --arch arm64` | 选 win-arm64 包，排除 osx/linux | ✅ `PowerShell-7.7.1-win-arm64.zip`（修复 osx 排除后） |
| 平台排除 | 同上 | osx/darwin/linux 包不出现在候选 | ✅ 已排除 |
| latest 无资产 fallback | `--repo microsoft/vscode` | latest 无资产 → 遍历最近 release；仍无则返回空（降级官网） | ✅ 返回空，触发降级 |
| 镜像生成 | github release 资产 URL | 输出 5 个 mirrors（官方 + 4 镜像前缀） | ✅ |

### 5. 端到端全链路
resolve（Notepad++ x64 安装版）→ co_dl 多源下载 → 大小校验 → 签名校验
- 选中：`npp.8.9.9.1.Installer.x64.exe`（expected 7048536）
- 下载后 size = 7048536，**MATCH=True** ✅
- Authenticode：**Status Valid**，签名者 `NOTEPAD++`（官方）✅

### 6. 路径偏好与解压（extract.py）
| 用例 | 输入 | 预期 | 实测 |
|------|------|------|------|
| sysinfo 新字段 | 运行 sysinfo.ps1 | 输出含 `d_drive_exists:true`、`portable_root:"D:\\PortableSoft"` | ✅ |
| zip 自动解压 | `--src npp...portable.x64.zip --dest D:\PortableSoft\Notepad++` | `type=done method=zipfile`，目标目录出现解压文件 | ✅ |
| 目标非空拒绝覆盖 | 同上目标已存在文件，不加 `--force` | `type=error` 提示非空，退出码 1 | ✅ |
| 目标非空强制覆盖 | 同上加 `--force` | 覆盖解压成功，`type=done` | ✅ |
| 7z 无工具降级 | `--src x.7z`（系统未装 7-Zip/WinRAR） | `type=need_manual`，退出码 2，给出 `suggest_dest` | ✅ 设计如此 |
| 不支持格式 | `--src a.txt` | `type=error` 不支持的格式 | ✅ |

---

## 二、回归用例清单（每次迭代跑）

```
# 下载器单元
python -u co_dl.py --url "https://gh-proxy.com/https://github.com/notepad-plus-plus/notepad-plus-plus/releases/download/v8.9.9.1/npp.8.9.9.1.portable.x64.zip" --out <tmp> --json
# 预期：最后一行 type=done，size=8369720

# 断点续传确定性
python -u test_resume.py   # 预期 RESULT: MATCH

# 多源切换
python -u co_dl.py --url "http://127.0.0.1:1/nope.zip" --url "<gh-proxy 直链>" --out <tmp> --json
# 预期：含「切换候选源 2/2」，最终 done

# resolve 默认
python -u resolve.py --repo notepad-plus-plus/notepad-plus-plus --arch x64
# 预期 selected 含 Installer.x64.exe，mirrors 长度 5

# resolve 便携
python -u resolve.py --repo notepad-plus-plus/notepad-plus-plus --arch x64 --portable
# 预期 selected 含 portable.x64.zip

# resolve ARM64 平台排除
python -u resolve.py --repo PowerShell/PowerShell --arch arm64
# 预期 selected 含 win-arm64，candidates 不含 osx/darwin/linux

# sysinfo
powershell -NoProfile -ExecutionPolicy Bypass -File sysinfo.ps1
# 预期输出含 arch/os/download_dir/d_drive_exists/portable_root/python 的合法 JSON

# extract zip
python -u extract.py --src "<某.zip>" --dest "<目标目录>"
# 预期 type=done；目标非空时预期 type=error（加 --force 覆盖）

# extract 7z 无工具
python -u extract.py --src "<某.7z>" --dest "<目标目录>"
# 预期 type=need_manual，退出码 2
```

---

## 三、边界与安全用例（预期行为）

| 场景 | 预期行为 |
|------|----------|
| x86 系统请求 x64 包 | resolve 给 x64 负分不选；Skill 提示不兼容，让用户确认 |
| 找不到任何官方直链 | 返回官网首页链接，绝不提供第三方下载站链接 |
| GitHub API 不可达（超时/限流） | resolve 输出 `error` + `fallback` 官网链接；Skill 降级用 WebFetch 解析页面 |
| 所有候选源均不可达 | co_dl 输出 error「所有候选源均不可达」；Skill 返回官网链接让用户手动下载 |
| 命中黑名单下载站 | Skill 直接丢弃该链接，重新找官方源 |
| 下载文件无数字签名 | 自动安装前完整警告；第二次明确“仍要执行”并记录 unsigned 后才可继续，HashMismatch 不可覆盖 |
| 链接返回 HTML（非文件） | Skill 检测 Content-Type 为 text/html 时放弃该源 |
| 测试版资产（alpha/beta/rc） | 默认排除；用户加 `--want-prerelease` 才允许 |
| 源码包（source/src/archive） | 排除，不当安装包给用户 |
| D 盘不存在 | sysinfo `d_drive_exists=false`，绿色包解压目标回退 `<download_dir>\<软件名>`，不写 D 盘 |
| 解压目标目录非空 | extract.py 默认拒绝覆盖并报错，用户确认后才加 `--force` |
| 7z/rar 无解压工具 | extract.py 返回 `need_manual`，提示手动解压，不自动下载/安装 7-Zip |
| 安装包下载完成 | autoInstall=false 时报告路径与手动操作；true 时按已确认计划安装并重跑同一 detect |

---

## 四、已知降级场景（设计如此，非 bug）
- **VSCode**：GitHub release 无 Windows 构建资产 → Skill 降级到 `code.visualstudio.com` 官网解析直链。
- **Python**：Windows 安装包在 `python.org`，不在 GitHub（cpython 只放源码）→ Skill 走官网域名白名单。
- **7-Zip**：`7-zip.org` 在部分网络不可达 → 用官方直链作首源，必要时返回官网引导手动下载；不使用第三方镜像的 7z 安装包（安全风险）。

---

## 五、融合编排确定性模拟（本次升级）

运行：

```
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\Test-CoDlPlan.ps1
```

测试在临时目录复制运行库并替换下载、签名和安装函数，不访问真实安装源、不运行真实安装器。通过标准：

| 用例 | 可观察结果 |
|------|------------|
| WhatIf | 只检测并输出 what_if，不创建下载目录 |
| 并行获取与独立回退 | 三个获取任务全部进入并行屏障；beta 命令行失败后独立走 co-dl |
| 两阶段自动安装 | 安装顺序 alpha → beta → payload；payload 获取前两个前置复测标记均已存在 |
| 必需项复测失败 | 安装器退出 0 仍判 needs_manual，本体 not_run_prerequisite_failed |
| 哈希不匹配 | status=hard_stop、退出码 2，不启动安装器 |
| 可选前置失败 | 首次 optional_prerequisites_failed、退出码 10；显式允许后 completed_with_warnings |
| 风险覆盖 | 无哈希且未签名先 needs_override；精确第二次确认后记录两项覆盖并执行模拟安装 |
| 黑名单来源 | 在下载和安装前 hard_stop |
| 文件名路径穿越 | `..\payload.msi` 被拒绝，不能离开已确认下载目录 |
| 非布尔安装模式 | 字符串 `"false"` 返回 invalid_plan，不能冒充 JSON false |

本次实际执行结果：上述 10 组全部 PASS。该结果只属于**确定性模拟**，不代表真实软件安装验证。
