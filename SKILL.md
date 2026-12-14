---
name: co-dl
description: 仅限 Windows 10/11，不做 macOS/Linux 适配。安全下载软件、AI 技能(skill)、IDE/浏览器插件、开发环境，并编排前置检测、并行下载、顺序安装与复测；资产只取官方或权威源，多线程加速+断点续传并校验。触发：下载软件、安全下载、官方直链、绿色版、下载 skill、下载插件、装环境、自动安装。不触发：网页浏览、非可执行资源、破解付费。
---

# CO-DL：官方纯净下载 Skill

## 解决的问题
浏览器搜软件 → 点进第三方下载站 → 下载到捆绑推广软件甚至病毒。本 Skill 只从**官方或权威渠道**确定资产，使用**多线程加速 + 断点续传**下载并校验；对明确声明的前置提供“并行获取、顺序安装、安装后复测”的可选编排。镜像只负责传输同一官方资产，不是可信性依据。

## 使用边界
本 Skill 是**宿主无关**的通用 Agent Skill：只依赖 `SKILL.md`、`references/` 与 `scripts/`，不调用任何宿主专有 API，安装位置也由 `scripts/` 相对自身推导；任何能加载 `SKILL.md` 的宿主（Claude Code、Trae 等）均可直接使用。

**平台约束（硬性）**：仅支持 Windows 10/11（PowerShell 5+）。检测、Authenticode 校验、PATH 刷新与安装编排均依赖 Windows 原生能力；macOS、Linux、WSL 一律不支持，也不做适配。识别到非 Windows 平台时，直接说明不支持并停止，不进入降级或“尽力而为”流程。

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

**输出（Output）：** 每次执行结束给出结构化结果
- `status`：succeeded / completed_with_warnings / needs_override / optional_prerequisites_failed / needs_manual / reboot_required / cancelled / hard_stop / failed
- `path`：每个前置和本体各自的下载或解压路径，不能用单个路径代替全部结果
- `sha256` / `signature`：实际哈希与 EXE/MSI 签名结果
- `retest`：passed / failed / not_declared / not_applicable
- `next_action`：手动安装、二次风险确认、接受可选失败、重启或特殊类型的官方操作

## 下载对象分类与路由

下载前先判断对象类别，决定后续**源规则**（sources.md）、**匹配规则**（matching.md）与**落位方式**（Step 5）：

| 类别 | 典型例子 | 源规则 | 落位方式 |
|------|----------|--------|----------|
| **软件** | 7-Zip、VS Code、Notepad++、Chrome | sources.md 一~五节 | 便携包解压；安装包由用户选择自动安装或仅下载 |
| **AI 技能 skill** | openai/skills 中的某个 skill、skills.sh 上的 skill、本地含 SKILL.md 的目录 | sources.md 第六节 | 说明特殊类型并确认后按 skill-creator 校验落位，不执行脚本 |
| **插件 / 扩展** | VS Code `.vsix`、浏览器扩展 | sources.md 第七节 | 官方支持的自动操作需两次确认；否则手动安装或官方商店引导 |
| **开发环境 / 运行时** | Python、Node、Go、JDK、conda、uv、docker 镜像 | sources.md 第八节 | 安装包走通用编排；Docker 说明后走官方 `docker pull` |

> 分类不清时先问用户一句（如「下载 Python 环境」可能指安装包，也可能指建虚拟环境），避免误下。

## 前置脚本与规则库
- **环境检测**：`scripts/check_env.ps1`（纯 PowerShell，不依赖 Python）→ 输出 JSON 并缓存到 `%LOCALAPPDATA%\co-dl\env.json`，含 `skill_dir` / `python` / `arch` / `os` / `download_dir` / `portable_root` / `ready` / `missing`。**所有路径与解释器均来自此缓存，禁止硬编码。**
- **环境补齐**：`scripts/setup.ps1`（纯 PowerShell）→ 仅用于 co-dl 引擎自身裸环境自举；先命令行下载，用户选择自动安装并完成风险确认后才执行。
- 系统信息：`scripts/sysinfo.ps1`（旧版，字段已被 check_env 覆盖，保留兼容）。
- 下载器：`scripts/co_dl.py`（多线程分片 + 断点续传 + 多源切换 + SSL 系统证书），依赖 Python ≥3.10 + requests + truststore。
- **通用协调器**：`scripts/Invoke-CoDlPlan.ps1` + `scripts/CoDl.Runtime.psm1`，自包含实现前置检测、逐对象回退、并行获取、顺序安装和复测，不依赖 MPB 目录。
- **模拟回归**：`scripts/Test-CoDlPlan.ps1`，使用临时模拟函数，不真实安装。
- 解压工具：`scripts/extract.py`（zip 内置解压；7z/rar 检测系统 7-Zip/WinRAR，无则提示手动）。
- 规则库：`references/sources.md`、`references/matching.md`；完整编排、计划结构、风险覆盖和硬停止见 [orchestration.md](references/orchestration.md)；自举引导见 `references/setup_guide.md`。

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
   - 向用户展示系统、架构、缺失项和用途，并询问选择“自动安装”还是“仅下载”。这是 co-dl 引擎自身的自举，不得与项目前置混为一谈。
   - 自动安装：第一次说明官方包无固定哈希等风险，第二次取得明确“仍要执行”后，运行 `setup.ps1 -AutoInstall -RiskOverrideConfirmation "仍要执行"`。脚本先 `winget download` / `pip download`，不在命令行下载阶段安装。
   - 仅下载：运行 `setup.ps1`（不加 `-AutoInstall`），汇报各文件位置、用途和手动操作。
   - 补齐后重跑 check_env 更新缓存，`ready=true` 再继续；安装器退出 0 但检测未通过仍算失败。
3. **路径纪律**：后续所有命令的路径一律用缓存字段替换，**禁止硬编码** `D:\Python3.14`、`C:\Users\x1339\...`、`D:\PortableSoft`：
   - Python 解释器 → 缓存的 `python`
   - skill 脚本路径 → 缓存的 `skill_dir`\scripts\xxx
   - 默认下载目录 → 缓存的 `download_dir`
   - 绿色包解压根 → 缓存的 `portable_root`（为 null 时回退 `download_dir`）
   - 架构匹配 → 缓存的 `arch`

### Step 0：对象分类与特殊类型说明
按「下载对象分类与路由」判定类别。skill、IDE/浏览器扩展、Docker 先说明类型、官方地址、官方支持的对应操作及影响；用户同意后才执行。通用协调器只处理普通 EXE/MSI 和 `installer=none` 的下载对象，绝不把特殊包当普通安装程序运行。

### Step 1：识别前置并询问安装方式
1. 只从项目官方文档、机器可读清单或用户明确声明提取前置，不从 `import`、文件名或经验猜测。未发现声明时如实说“未发现明确前置声明”，不断言无前置。
2. 按 `references/orchestration.md` 为每个前置和本体整理 `detect`，运行同一检测，区分已满足、明确缺失和无法确定。
3. 有明确缺失前置时，询问是否自动安装缺失前置及项目本体；没有明确缺失前置时，直接确认本体保存位置，再询问下载后是否自动安装。
4. 用户拒绝自动安装时，全部对象只下载；不得借“命令行包管理器”名义变向安装。

### Step 2：检索官方资产并确认计划
1. 查 `references/sources.md`，用 WebSearch/WebFetch、官方 GitHub Releases API 或官方包管理器元数据确认官网、发布者、版本和资产。
2. 用 `references/matching.md` 匹配当前 `arch`、稳定版本与包类型。直接资产必须有官方 `officialHosts`；GitHub 必须固定官方 `repo` 和确切 `tag`。
3. 每个对象分别确定“命令行仅下载 → 不支持/失败则 co-dl → 校验”的计划。目前命令行实现为 `winget download`，不得改成 `winget install` / `choco install`。
4. 官方 URL 排第一；gh-proxy 等仅作为同一官方 GitHub Release 资产的传输候选，不能作为来源可信性依据。
5. 下载前逐项展示名称、用途、版本、架构、官方来源、预计大小、保存位置；安装包另展示安装方式、权限与复测。便携包确认解压目标，默认 `<portable_root>\<软件名>`，无 D 盘时回退 `<download_dir>\<软件名>`。
6. 按 orchestration.md 生成确切 JSON 计划。EXE/MSI 的自定义静默参数必须附厂商文档 `silentArgsSource`，不猜参数。

### Step 3：风险确认与 WhatIf
- 命中官方包无哈希、未签名、未知签名者、无静默参数需交互安装或特殊类型官方自动操作时，第一次完整说明风险及人工备选；只有第二次用户明确回复“仍要执行”，才记录对应覆盖并执行。硬停止绝不询问覆盖。
- 先运行无 `-Execute` 的协调器 WhatIf，检查计划和当前检测；WhatIf 不下载、不安装、不写运行状态。
- 用户已确认计划后加 `-Execute` 运行。不得把 WhatIf 或模拟测试汇报成真实安装。

### Step 4：两阶段执行
**自动安装（`autoInstall=true`）：**
1. 所有缺失前置并行获取与校验，每个对象独立回退。
2. 下载完成后按 `dependsOn` 顺序逐个安装；每次安装后刷新 PATH，重跑同一 `command` / `registry` / `file` 检测。安装器退出 0 但检测失败仍失败。
3. 必需项失败或待风险确认时阻止本体；可选项失败返回 `optional_prerequisites_failed`，询问后才可以 `-AllowOptionalFailure` 继续。
4. 必需前置全部满足并复测后，才独立获取、校验和安装本体。本体有检测声明则复测，无则明确 `retest=not_declared`。
5. `3010` 停止并要求重启；`1223` 按权限取消；其他错误先读日志，不盲目重试。

**仅下载（`autoInstall=false`）：** 所有缺失前置与本体并行获取，绝不运行安装器；逐项报告位置、用途、校验与手动操作。

### Step 5：校验与特殊收尾
- 通用协调器已检查文件存在性、声明大小、SHA-256 和 EXE/MSI Authenticode。`HashMismatch`、无效签名、架构不兼容和非官方来源均硬停止。
- 便携 `.zip/.7z/.rar` 使用现有 `extract.py` 解压到已确认目标；无 7z/rar 工具时给出手动操作，不擅自新增前置。
- **AI skill**：按 skill-creator Install 校验和原子落位；只读文件，不执行第三方 skill 脚本。全局位置按宿主约定（如 Claude Code `~/.claude/skills`、Trae `~/.trae-cn/skills` 或 `~/.trae/skills`），项目位置由用户明确选择。
- **IDE 扩展**：只有官方 IDE/CLI 明确支持且用户完成两次确认才自动操作；否则报告 `.vsix` 路径并提示“从 VSIX 安装”。
- **浏览器扩展**：只引导官方商店，不直抓第三方 `.crx/.xpi`。
- **Docker**：说明镜像、tag、发布者与官方命令影响，用户两次确认后才执行 `docker pull`。

### Step 6：结果汇报
逐项列出前置与本体的状态、用途、文件位置、实际 SHA-256、签名、安装退出码和复测结果；同时给出 `%LOCALAPPDATA%\co-dl\runs\<plan-id>\status.json` 与日志位置。明确区分静态校验、WhatIf、模拟和真实安装。

---

## 降级容错
- **环境未就绪**：按 Step -1 询问自动安装或仅下载；自举后必须重跑检测。
- 命令行下载不支持、不可用、失败或产物不唯一：仅当前对象回退 co-dl，不影响其他对象。
- co-dl 依赖/参数错误、全部候选源不可达或找不到官方直链：返回官方页面和已保留的断点/日志，绝不提供第三方下载站。
- 架构无匹配：列出官方可用资产让用户改选，不下载不兼容包。
- D 盘不存在：便携包目标回退 `<download_dir>\<软件名>`。
- 无 7z/rar 工具或解压目标非空：按 extract.py 的手动/确认分支处理，不盲目覆盖或新增前置。
- 必需前置失败：阻止本体；可选前置失败：警告并询问。`3010` 停止等待重启。

## 可覆盖风险（两次提示）
仅以下情况可在第一次完整提示后，凭第二次明确“仍要执行”继续：官方包无哈希 `no_hash`、未签名 `unsigned`、未知签名者 `unknown_signer`、无可靠静默参数而改交互安装 `interactive_install`，以及特殊类型官方支持的自动操作。覆盖按对象记录于执行计划和状态，不是全局放行；详见 [orchestration.md](references/orchestration.md)。

## 硬停止（不可覆盖）
即使用户坚持也不得继续：
- 哈希不匹配、`HashMismatch`、无效/异常签名或声明大小不一致。
- 架构不兼容、非官方或非权威来源、命中黑名单，或把镜像当独立可信来源。
- 破解、盗版、绕过付费或许可机制。
- 猜测 EXE 静默参数或安装属性、绕过 UAC/权限取消/其他安全机制。
- 执行第三方 skill 未知脚本，或把 skill/扩展包当普通安装程序运行。

其他长期禁止项：不使用第三方下载站或捆绑下载器；不把源码包当安装包；不启用 `--insecure`（用户明确知晓自签风险并同意时也只能单独评估，不能覆盖硬停止）；浏览器扩展不离开官方商店。

## 关键命令速查
> `<skill_dir>`、`<python>` 均来自 `%LOCALAPPDATA%\co-dl\env.json` 缓存（Step -1 检测所得），**禁止硬编码**。

```
# 环境检测（首次必跑；之后读缓存自动跳过；-Force 强制重检、-Check 只检不写缓存）
powershell -NoProfile -ExecutionPolicy Bypass -File "<skill_dir>\scripts\check_env.ps1"

# 引擎自举：默认仅下载；自动安装需两次确认后的明确参数
powershell -NoProfile -ExecutionPolicy Bypass -File "<skill_dir>\scripts\setup.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -File "<skill_dir>\scripts\setup.ps1" -AutoInstall -RiskOverrideConfirmation "仍要执行"

# 通用计划：先 WhatIf，再执行；模拟回归不真实安装
powershell -NoProfile -ExecutionPolicy Bypass -File "<skill_dir>\scripts\Invoke-CoDlPlan.ps1" -PlanPath "<plan.json>"
powershell -NoProfile -ExecutionPolicy Bypass -File "<skill_dir>\scripts\Invoke-CoDlPlan.ps1" -PlanPath "<plan.json>" -Execute
powershell -NoProfile -ExecutionPolicy Bypass -File "<skill_dir>\scripts\Test-CoDlPlan.ps1"

# 下载（多源切换 + 进度 JSON）
& "<python>" -u "<skill_dir>\scripts\co_dl.py" --url "<源1>" --url "<源2>" --out "<目录>" --json

# 解压绿色压缩包（zip 内置 / 7z-rar 检测外部工具）
& "<python>" -u "<skill_dir>\scripts\extract.py" --src "<压缩包>" --dest "<解压目标>"

# 哈希
Get-FileHash "<文件>" -Algorithm SHA256

# 数字签名
Get-AuthenticodeSignature "<文件>"
```
