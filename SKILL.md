---
name: co-dl
description: 安全下载 Windows 软件、AI 技能(skill)、IDE/浏览器插件、开发环境与运行时。仅从官方可信渠道取直链，自动匹配架构/版本，多线程加速+断点续传并校验完整性与签名。触发：下载软件、安全下载、官方直链、纯净版、绿色版、免安装、下载 skill、下载插件、装环境。不触发：普通网页浏览、已给直链只需保存、下载视频/文档/图片等非可执行资源。
---

# CO-DL：官方纯净下载 Skill

## 解决的问题
浏览器搜软件 → 点进第三方下载站 → 下载到捆绑推广软件甚至病毒。本 Skill 强制只从**官方可信渠道**取直链，**多线程加速 + 断点续传**下载，**校验完整性**，并对抗国外源不稳定。

## 使用边界
**Use this skill when（启用）：**
- 用户意图是「下载某个软件/环境/skill/插件到本地」，且未直接提供确定的官方直链
- 触发词：下载软件、安全下载、官方直链、纯净版、绿色版、免安装、下载 skill、下载插件、装环境
- 需要校验下载文件的完整性、哈希或数字签名

**Do NOT use this skill when（不启用）：**
- 普通网页浏览、信息查询
- 用户已给出确定直链、只需保存到本地
- 下载视频、文档、图片、音频等非可执行资源
- 破解版、盗版、付费资源

## 输入 / 输出
**输入（Input）：**
- 用户请求：目标名称 + 类别（软件 / skill / 插件 / 环境）
- 环境缓存：`%LOCALAPPDATA%\co-dl\env.json`（Step -1 产出），提供 `python` / `skill_dir` / `arch` / `download_dir` / `portable_root` / `ready`

**输出（Output）：** 每次下载结束给出结构化结果
- `status`：success / failed / need_manual
- `path`：下载或解压后的文件路径
- `sha256`：文件哈希（若计算）
- `signature`：数字签名校验结果（exe/msi）
- `next_action`：用户下一步应做的事（如「双击安装」「在 IDE 中从 VSIX 安装」）

## 下载对象分类与路由

下载前先判断对象类别，决定后续**源规则**（sources.md）、**匹配规则**（matching.md）与**落位方式**（Step 5）：

| 类别 | 典型例子 | 源规则 | 落位方式 |
|------|----------|--------|----------|
| **软件** | 7-Zip、VS Code、Notepad++、Chrome | sources.md 一~五节 | 解压到 PortableSoft / 提示手动安装 |
| **AI 技能 skill** | openai/skills 中的某个 skill、skills.sh 上的 skill、本地含 SKILL.md 的目录 | sources.md 第六节 | 装到全局或项目 skill 目录 |
| **插件 / 扩展** | VS Code `.vsix`、浏览器扩展 | sources.md 第七节 | `.vsix` 提示用 IDE 安装；浏览器引导到官方商店 |
| **开发环境 / 运行时** | Python、Node、Go、JDK、conda、uv、docker 镜像 | sources.md 第八节 | 提示手动安装；docker 镜像走 `docker pull` |

> 分类不清时先问用户一句（如「下载 Python 环境」可能指安装包，也可能指建虚拟环境），避免误下。

## 前置脚本与规则库
- **环境检测**：`scripts/check_env.ps1`（纯 PowerShell，不依赖 Python）→ 输出 JSON 并缓存到 `%LOCALAPPDATA%\co-dl\env.json`，含 `skill_dir` / `python` / `arch` / `os` / `download_dir` / `portable_root` / `ready` / `missing`。**所有路径与解释器均来自此缓存，禁止硬编码。**
- **环境补齐**：`scripts/setup.ps1`（纯 PowerShell）→ 检测到缺失项后自动/引导补齐；安装直链按本机架构动态匹配（不写死）。
- 系统信息：`scripts/sysinfo.ps1`（旧版，字段已被 check_env 覆盖，保留兼容）。
- 下载器：`scripts/co_dl.py`（多线程分片 + 断点续传 + 多源切换 + SSL 系统证书），依赖 Python ≥3.10 + requests + truststore。
- 解压工具：`scripts/extract.py`（zip 内置解压；7z/rar 检测系统 7-Zip/WinRAR，无则提示手动）。
- 规则库：`references/sources.md`、`references/matching.md`；安装引导：`references/setup_guide.md`。

---

## 工作流（六步 + 环境前置检测）

> 每一步失败都对应「降级容错」中的明确分支；关键节点遵循「执行 → 校验 → 失败则回退修正 → 再校验」的反馈闭环，不自由发挥。

### Step -1：环境检测与前置补齐（每次任务开始前，读缓存可跳过）
co-dl 的下载器依赖 Python ≥3.10 + requests + truststore。开始任何下载前先确认环境就绪：

1. **读缓存**：检查 `%LOCALAPPDATA%\co-dl\env.json` 是否存在且 `ready=true`：
   - 是 → 取出 `python`、`skill_dir`、`download_dir`、`portable_root`、`arch`、`os` 字段备用，**直接跳到 Step 0**（不重复检测，不占用时间）。
   - 否 → 运行检测脚本（脚本在 `<skill_dir>\scripts\` 下，会用自身位置自动算出上级 skill 目录并写入缓存）：
     ```
     powershell -NoProfile -ExecutionPolicy Bypass -File "<skill_dir>\scripts\check_env.ps1"
     ```
     解析输出 JSON，取上述字段备用。
2. **若 `ready=false`（存在 required 缺失项）**：
   - 向用户展示：系统 / 架构、缺失项列表（`missing` 字段）。
   - 若宿主支持**交互式 UI**（弹窗 / 分步提问 / 选项卡）：用它一步步引导用户补齐，流程参考 `references/setup_guide.md`。
   - 纯对话环境：输出 setup_guide.md 对应步骤，并执行 `scripts/setup.ps1` 帮能帮的部分（自动 pip 装库 / winget 装 Python / 按本机架构下载安装包到下载目录）。
   - ⚠️ **安全红线**：不自动运行任何 `.exe` / `.msi` 安装包，下载后提示用户手动双击；winget install 属于系统包管理器，在告知用户后执行。
   - 补齐后重跑 check_env 更新缓存，`ready=true` 再继续。
3. **路径纪律**：后续所有命令的路径一律用缓存字段替换，**禁止硬编码** `D:\Python3.14`、`C:\Users\x1339\...`、`D:\PortableSoft`：
   - Python 解释器 → 缓存的 `python`
   - skill 脚本路径 → 缓存的 `skill_dir`\scripts\xxx
   - 默认下载目录 → 缓存的 `download_dir`
   - 绿色包解压根 → 缓存的 `portable_root`（为 null 时回退 `download_dir`）
   - 架构匹配 → 缓存的 `arch`

### Step 0：对象分类
按上方「下载对象分类与路由」判定类别。**软件 / 环境**走完整 Step1~5；**skill** 的落位见 Step 5-skill；**插件**的落位见 Step 5-插件。后续每步都按该类别选对应的源规则与匹配规则。

### Step 1：触发确认
向用户确认（能用默认值就不打断）：
1. **软件名**（用户已说则直接用）
2. **下载存放目录**（安装包/压缩包先下载到哪）：默认 = check_env 缓存的 `download_dir`（系统下载目录，如 `C:\Users\<用户名>\Downloads`）；若缓存的 `d_drive_exists=true`，额外提供选项 `portable_root`（通常为 `D:\PortableSoft`）。用户可直接输入任意自定义路径，或说"浏览"触发文件夹选择对话框选位置。
3. **解压/安装目标**（下载完成后放哪/装哪）：
   - 绿色压缩包（.zip/.7z/.rar）：默认解压到 `<portable_root>\<软件名>`（D 盘存在时即 `D:\PortableSoft\<软件名>`），否则回退 `<download_dir>\<软件名>`
   - 安装包（.exe/.msi/.msix）：不自动安装，下载后提示建议安装路径，由用户手动运行
4. **偏好**：安装版 vs 便携版？最新稳定版 vs LTS？（不指定默认：最新稳定版 + 安装版）

系统信息已在 Step -1 的 check_env 缓存（`%LOCALAPPDATA%\co-dl\env.json`）中，直接读取 `arch`（架构匹配）、`download_dir`（默认下载目录）、`d_drive_exists` 与 `portable_root`（绿色包默认解压根目录）字段使用，无需重复运行 sysinfo。

### Step 2：官方源检索（AI 主导 + 规则库约束）
1. 查 `references/sources.md` 白名单，看该软件是否已有官方域名记录。
2. 用 WebSearch 搜「<软件名> 官方下载 / official download」，定位**官网域名**。
3. 用 WebFetch 打开官网下载页，或直接调用 GitHub Releases API：
   - 若软件在 GitHub：`https://api.github.com/repos/<owner>/<repo>/releases/latest`，取 `assets[].browser_download_url`
   - 若在官网：从页面 HTML 提取下载直链（`href` 指向 `.exe/.msi/.zip` 等）
4. 用 `references/matching.md` 筛选：排除非 Windows / 源码 / 测试版，按架构、包类型选最优资产。
5. **安全校验**：选中的直链域名必须在白名单内；若命中 `sources.md` 黑名单，立即丢弃重新找。
6. 生成候选源列表：官方直链 + 镜像加速前缀（见 `sources.md` 第三节）。

> 找不到官方直链时：返回官网首页引导用户自行下载，**绝不**用第三方站链接充数。

### Step 3：参数确认
向用户展示（简洁）：
- 软件名 / 版本 / 架构匹配结果
- 下载存放目录 + 解压/安装目标（按包类型）
- 候选源（官方 + 镜像）
- 预计文件大小（若已知，resolve 或 HEAD 探测所得）

让用户确认后再下载。用户可修改版本/下载目录/解压目标/是否便携版。

### Step 4：调用下载器
构造命令（多源用逗号分隔或多次 `--url`，下载器会按序自动切换）。**`python` 路径与脚本路径均取自 Step -1 缓存，禁止硬编码**：
```
& "<缓存的 python>" -u "<缓存的 skill_dir>\scripts\co_dl.py" `
  --url "<官方直链>" --url "<gh-proxy 镜像直链>" `
  --out "<保存目录>" --threads 8 --json
```
- 用 `--json` 以便解析进度；解析最后一行 `{"type":"done",...}` 或 `{"type":"error",...}`。
- 下载器已自动处理：Range 不支持回退单线程、断点续传（中断后重跑同一命令即恢复）、SSL 系统证书。
- 必须用 `-u` 无缓冲，避免 stdout 缓冲丢进度。
- 若缓存的 `python` 为空、或脚本调用失败（退出码 2），走降级容错：返回官方直链让用户手动下载。

### Step 5：校验收尾（先校验，再按包类型分流）
**完整性校验**（所有包都做）：
1. **文件存在性**：确认 `done` 输出的 `path` 文件存在。
2. **大小校验**：若已知官方 size，比对下载文件大小是否一致。
3. **哈希校验（若官方提供）**：官网若给 SHA256/MD5，用 `Get-FileHash <path> -Algorithm SHA256` 比对。
4. **数字签名校验（exe/msi）**：`Get-AuthenticodeSignature <path>`，Status 应为 `Valid` 且签名者与软件官方相关；若为 `NotSigned` 或 `HashMismatch`，明确警告用户。

**按包类型收尾**：
- **绿色压缩包（.zip）**：自动解压到 Step1 确认的解压目标（`<portable_root>\<软件名>` 或 `<download_dir>\<软件名>`）：
  ```
  & "<缓存的 python>" -u "<缓存的 skill_dir>\scripts\extract.py" --src "<压缩包>" --dest "<解压目标>"
  ```
  解析输出 JSON：`type=done` → 报告解压完成路径；`type=error` → 报告失败原因。
- **绿色压缩包（.7z/.rar）**：同上调用 extract.py；它会检测系统 7-Zip/WinRAR，有则自动解压（`type=done`），无则返回 `type=need_manual`（退出码 2）→ 提示用户手动解压，给出压缩包路径与建议目标路径，**不自动下载解压工具**。
- **安装包（.exe/.msi/.msix）**：报告文件大小、保存路径与建议安装路径，**不自动运行**；询问是否打开所在文件夹，由用户手动双击安装。

**按对象类别收尾（skill / 插件 / 环境）**：
- **AI 技能（skill 目录 / 含 SKILL.md 的 zip）**：
  - 校验：检出或解压后确认根目录存在 `SKILL.md`，frontmatter 的 `name` 合法且与目录名一致；**不执行 skill 内任何脚本**（仅读文件做格式校验，按 skill-creator 的 Install 校验规则）。
  - 落位：问用户装到「全局」还是「当前项目」。全局 → `<userHome>/.trae-cn/skills/<name>/`；项目 → `<workspace>/.trae/skills/<name>/`。用复制原子落盘，完成后报告路径；不把下载的第三方 skill vendoring 进项目，除非用户明确要求。
  - 安全：来源必须在 sources.md 第六节白名单内；来路不明的 skill zip 一律拒绝。
- **IDE 插件（.vsix）**：下载完成后报告路径，提示用户在 IDE 中用「从 VSIX 安装」手动加载，**不自动安装**；来源限 `marketplace.visualstudio.com` / `open-vsx.org`。
- **浏览器扩展**：**不直接下载** `.crx`/`.xpi` 文件（篡改风险高），返回官方商店页链接让用户在商店内一键安装。
- **开发环境 / 运行时**：安装包与软件一致——报告大小、保存路径与建议安装路径，**不自动运行**；docker 镜像不由本 skill 下载文件，提示用户执行 `docker pull <image>`。

---

## 降级容错
- **环境未就绪（check_env `ready=false`）**：不强行下载，按 Step -1 引导用户补齐前置（运行 `setup.ps1` 或参考 `setup_guide.md`）；补齐后重跑检测。纯对话环境输出详细步骤，有交互 UI 的宿主用弹窗/分步引导。
- 下载器调用失败（依赖缺失/参数错误，退出码 2）：把官方直链直接返回给用户，让用户在浏览器手动下载，并说明原因。
- 所有候选源均不可达：提示用户网络问题，返回官网下载页链接让用户手动下。
- 找不到官方直链：返回官网首页，绝不提供第三方下载站链接。
- 架构无匹配：向用户说明，列出可用版本让用户选，不擅自下载不兼容的包。
- **D 盘不存在**：绿色包解压目标回退到 `<download_dir>\<软件名>`，不强制写 D 盘。
- **无解压工具（7z/rar）**：extract.py 返回 `need_manual`，提示用户手动解压并给出建议路径，不自动下载/安装 7-Zip。
- 解压目标目录非空：extract.py 默认拒绝覆盖，需用户确认后加 `--force`。
- 默认**只下载不安装**；用户明确要求安装时，下载完成后提示用户运行安装包（不自动执行，避免安全风险）。

## 安全红线（DO NOT）
- ❌ 不从任何第三方下载站（见 sources.md 黑名单）取链接，即使搜索结果排第一。
- ❌ 不下载带捆绑器的安装包（文件名含 `_setup` 且来源非官方、或下载站"高速下载器"）。
- ❌ 不在未确认来源时自动运行/安装下载的文件。
- ❌ 不跳过架构匹配给 x86 系统下 x64 包（反之亦然）。
- ❌ 不用 `--insecure` 除非用户明确知晓自签证书风险并同意。
- ❌ 不把源码包（source/archive）当安装包给用户。
- ❌ 不安装来源不在白名单的 skill；安装 skill 时不执行其中的任何脚本。
- ❌ 不下载第三方扩展站的 `.vsix`/`.crx`/`.xpi`；浏览器扩展只引导到官方商店。
- ❌ 不自动安装或运行下载的插件、环境安装包，需用户手动确认。

## 关键命令速查
> `<skill_dir>`、`<python>` 均来自 `%LOCALAPPDATA%\co-dl\env.json` 缓存（Step -1 检测所得），**禁止硬编码**。

```
# 环境检测（首次必跑；之后读缓存自动跳过；-Force 强制重检、-Check 只检不写缓存）
powershell -NoProfile -ExecutionPolicy Bypass -File "<skill_dir>\scripts\check_env.ps1"

# 环境补齐（检测到缺失时运行；-DryRun 只打印计划不执行）
powershell -NoProfile -ExecutionPolicy Bypass -File "<skill_dir>\scripts\setup.ps1"

# 下载（多源切换 + 进度 JSON）
& "<python>" -u "<skill_dir>\scripts\co_dl.py" --url "<源1>" --url "<源2>" --out "<目录>" --json

# 解压绿色压缩包（zip 内置 / 7z-rar 检测外部工具）
& "<python>" -u "<skill_dir>\scripts\extract.py" --src "<压缩包>" --dest "<解压目标>"

# 哈希
Get-FileHash "<文件>" -Algorithm SHA256

# 数字签名
Get-AuthenticodeSignature "<文件>"
```
