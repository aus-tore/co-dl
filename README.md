<div align="center">

# co-dl

**官方纯净下载 Skill · 先校验，再安装，硬停止不可越**

**平台：仅 Windows 10/11 · 不做 macOS / Linux 适配**

[![Platform](https://img.shields.io/badge/Platform-Windows%2010%2F11%20only-0078D4)](#-平台支持)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](#-许可协议)
[![Agent Skill](https://img.shields.io/badge/Agent%20Skill-Portable-00B4D8)](#-安装)
[![Hosts](https://img.shields.io/badge/Hosts-Claude%20Code%20%7C%20Trae%20%7C%20Any%20SKILL.md-4B5563)](#-安装)
[![GitHub stars](https://img.shields.io/github/stars/aus-tore/co-dl?style=social)](https://github.com/aus-tore/co-dl/stargazers)

让 AI 对话框变成你的**官方纯净下载器**：说出软件名 → 确认官方资产 → 多线程加速 / 断点续传 → 校验大小、SHA-256 与数字签名 → 由你选择只下载，或编排前置、安装并复测。

拒绝第三方下载站 · 拒绝捆绑推广 · 自动安装需两次确认 · 硬停止不可覆盖

<sub>A Windows-only Agent Skill (plain SKILL.md + references + scripts) for safe downloads: official-source-only assets, resumable multi-thread transfers, integrity and Authenticode checks, optional prerequisite-aware installation with post-install retest. Host-agnostic (any tool that loads SKILL.md); **Windows 10/11 only — no macOS or Linux port**.</sub>

</div>

---

## 这是什么

co-dl 是一个**通用宿主、单一平台**的 Agent Skill——只由 `SKILL.md` + `references/` + `scripts/` 组成，不调用任何宿主专有 API，因此不绑定具体产品：Claude Code、Trae，或任何能加载 `SKILL.md` 的对话式工具，把目录放进它的 skills 目录即可使用。但它**只支持 Windows 10/11**，不提供 macOS / Linux 版本。一句话概括：**把“找个软件装上”变成一条可审计的链路**。

它只做三件事：

1. **确定资产**——软件、版本、发布者只来自官网、官方 GitHub Releases 或官方包管理器元数据。gh-proxy 这类镜像只负责把同一份官方文件传得更快，不参与“该信谁”的判断。
2. **可靠取回**——真实探测服务器是否支持分片，支持才多线程；进度落盘，中断重跑即续传；完成后核对文件大小、SHA-256 与 Authenticode 签名。
3. **可选安装**——只有你明确选择自动安装，它才按“缺失前置并行下载 → 依赖顺序逐个安装 → 重跑同一检测”推进；否则只交付文件、位置与手动操作。

它**不是**软件商店、通用包管理器，也不是破解/绕付费工具，更不是“点一下就替你装完”的黑箱：每个对象都要先确认来源、版本、用途和保存位置。

---

## 🪟 平台支持

**仅 Windows 10/11，不计划、也不接受其他平台的适配版本。**

| 平台 | 支持 | 说明 |
|------|------|------|
| Windows 10 / 11（x64、ARM64、x86） | ✅ | PowerShell 5+；脚本、检测、签名校验与安装编排均为 Windows 原生实现 |
| macOS | ❌ | 不提供 bash/zsh 版检测与安装脚本，也不做跨平台证书与路径适配 |
| Linux / WSL | ❌ | 同上；不提供 systemd、apt/dnf 等包管理路径 |

“通用”指的是**宿主无关**（任何能加载 `SKILL.md` 的工具都能用），不是跨操作系统。平台差异不在本项目的支持范围内；在 macOS / Linux 上调用时，skill 会直接说明不支持并停止，不会退化成半可用的流程。

---

## 原理

整条链路只守几条不变量，其余实现都服务于它们。

### 1. 资产只有一个事实来源

版本号、发布者、下载地址必须能追到官方发布链；镜像不是来源。这条决定了后面所有校验是否有意义——从错误的地方取到“哈希正确”的文件，依然是错的。

### 2. 传输加速与可信判断分离

镜像只解决“快”，不解决“信”。官方 URL 永远排第一，镜像只作为同一资产的传输候选；判断来源时只看官方主机，不看镜像域名。

### 3. 只在服务器真的支持时才分片

很多服务器在 `HEAD` 里声称支持 Range，实际却忽略它。下载器会发一次真实的 `GET Range: bytes=0-0`，只有返回 `206` 才启用多线程；否则回退单线程流式下载——宁可慢，也不拼出一个损坏的文件。

### 4. 进度必须能跨进程恢复

分片进度写入 sidecar 元数据文件，并在下载过程中持续更新。断网、关窗、杀进程之后重跑同一条命令，已完成的分片直接跳过，未完成的分片从断点继续。

### 5. 换源只在“不可达”时发生

源不可达 → 换下一个候选；源可达但下载失败 → **保留断点、不换源**，直接报错让你重跑。换源会丢弃已有进度，所以这条边界必须写死。

### 6. 证书信任交给操作系统

复用 Windows 证书存储，而不是只用 Python 自带的根证书。这样企业代理、杀毒软件的 HTTPS 中间人证书能被正常校验，不必为了下载成功去关掉 TLS 校验。

### 7. 安装是独立决定，不是下载的副作用

默认只下载。前置只采信官方文档、机器可读清单或你的明确说明，不从 `import` 或文件后缀猜；多个缺失前置并行取回，但安装器永远按依赖顺序逐个启动，因为并发安装会互相踩环境。

### 8. “装好了”要用同一个检测证明

安装器返回 0 不算成功。流程会刷新 PATH，再跑一遍安装前用的同一个 `command` / `registry` / `file` 检测；本体没有检测声明时，结果会明确写“未进行独立安装后复测”，而不是默认通过。

### 9. 决定权有边界

官方包没哈希、未签名、签名者未知、只能交互安装——这些风险完整讲清后，你说“仍要执行”才继续，并按对象记录。但哈希不匹配、签名无效、架构不兼容、来源非官方、猜安装参数、绕 UAC 属于**硬停止**：再说一次也不执行。

---

## 适用与不适用

| 场景 | 是否启用 | 典型说法 |
|------|----------|----------|
| 下载并可选安装 Windows 软件 / 安装包 | ✅ | 下载个绿色版 7-Zip、下载 Notepad++ 安装版到 D 盘 |
| 搭建开发环境 / 运行时 | ✅ | 装个 Python 环境、装 Node 并配好前置 |
| 安装 AI skill、IDE 插件 | ✅ | 帮我下载这个 skill、装个 VS Code 扩展 |
| 校验一个已下载文件的哈希或签名 | ✅ | 帮我核对这个安装包的签名 |
| 普通网页浏览、资料查询 | ❌ | 这个软件官网是什么 |
| 已给出确定直链，只需保存 | ❌ | 把这个链接存到 D 盘 |
| 视频、文档、图片等非可执行资源 | ❌ | 下载这个 PDF |
| 破解、盗版、绕付费 | ❌ | 帮我下个破解版 |
| 在 macOS / Linux / WSL 上运行 | ❌ | 帮我在 Mac 上装个 Python |

英文检索关键词：safe download、official download、download installer、portable app、set up runtime、prerequisite installation。

---

## 📖 目录

- [这是什么](#这是什么)
- [平台支持（仅 Windows）](#-平台支持)
- [原理](#原理)
- [适用与不适用](#适用与不适用)
- [它解决什么问题](#-它解决什么问题)
- [核心特性](#-核心特性)
- [支持下载的对象](#-支持下载的对象)
- [安装](#-安装)
- [快速开始](#-快速开始)
- [工作流程](#-工作流程)
- [目录结构](#-目录结构)
- [安全边界与可覆盖风险](#安全边界与可覆盖风险)
- [硬停止（不可覆盖）](#硬停止不可覆盖)
- [裸环境自举](#-裸环境自举)
- [降级容错](#-降级容错)
- [测试与验证](#-测试与验证)
- [贡献](#-贡献)
- [许可协议](#-许可协议)

---

## 🎯 它解决什么问题

浏览器搜软件 → 点进第三方下载站 → 下载到捆绑推广软件甚至病毒。

`co-dl` 把“官方资产确认 + 前置检测 + 加速下载 + 校验 + 可选安装复测”固化成可复用 Skill。资产、版本和发布者只由**官方或权威渠道**确定；多线程加速并断点续传，下载后校验大小、哈希和数字签名。镜像只传输同一官方资产，不能替代来源判断。

---

## ✨ 核心特性

| 能力 | 说明 |
|------|------|
| 🛡️ **官方或权威资产** | 官网、官方 GitHub Releases、官方包管理器元数据；第三方下载站一律进黑名单 |
| ⚡ **多线程加速** | HTTP Range 分片（默认 8 线程，每片约 1MB），不支持 Range 自动回退单线程 |
| 🔄 **断点续传** | sidecar `.tmp.meta` 记录每片进度，中断后重跑同一命令即恢复，跨进程可靠 |
| 🌐 **镜像仅传输加速** | 官方源优先；gh-proxy 等只传同一官方 Release 资产，不是独立可信来源 |
| 🔐 **完整性校验** | 文件存在性 / 大小比对 / SHA256 / Authenticode；哈希不匹配与无效签名硬停止 |
| 🖥️ **架构动态匹配** | 按本机 x64 / ARM64 / x86 选包，固定确切稳定版本，不猜兼容资产 |
| 🧩 **前置编排** | 仅采信明确声明；缺失前置并行下载、按依赖顺序安装，每项独立回退与复测 |
| 🪟 **裸环境可自举** | 纯 PowerShell 检测，winget/pip 先下载；自动安装需明确选择与第二次风险确认 |
| **两阶段安装** | 必需前置全部安装并复测后才获取本体；本体无检测声明时明确未独立复测 |
| 🚫 **硬停止不可覆盖** | 非官方来源、架构不兼容、哈希/签名异常、猜参数、绕 UAC 等一律停止 |

---

## 📦 支持下载的对象

| 类别 | 例子 | 落位方式 |
|------|------|----------|
| **桌面软件** | 7-Zip、VS Code、Notepad++、Chrome | 绿色包解压；安装包由用户选择自动安装或仅下载 |
| **AI 技能 skill** | GitHub 仓库中的 skill、skills.sh 条目 | 特殊类型确认后校验落位，不执行其中脚本 |
| **插件 / 扩展** | VS Code `.vsix`、浏览器扩展 | 官方支持的自动操作需两次确认；浏览器扩展只引导官方商店 |
| **开发环境 / 运行时** | Python、Node、Go、JDK、conda、uv、Docker | 安装包走前置编排；Docker 说明后走官方 `docker pull` |

---

## ⚙️ 安装

### 前提
- **Windows 10/11**（PowerShell 5+）——macOS / Linux 不支持，也没有适配计划
- 任意能加载 `SKILL.md` 的宿主（Claude Code、Trae 等；其他工具把它放进自己的 skills / 指令目录即可）
- 下载加速功能需 Python ≥ 3.10 + `requests` + `truststore`（**没有也没关系，首次使用会自动引导补齐**，见[裸环境自举](#-裸环境自举)）

### 放到宿主的 skills 目录（任选其一）

| 宿主 | 全局目录 | 项目目录 |
|------|----------|----------|
| Claude Code | `~/.claude/skills/co-dl/` | `<项目>/.claude/skills/co-dl/` |
| Trae | `~/.trae-cn/skills/co-dl/`（CN 版）、`~/.trae/skills/co-dl/`（国际版） | `<项目>/.trae/skills/co-dl/` |
| 其他宿主 | 其文档声明的 skills 目录 | 同左 |

> 目录名必须保持 `co-dl`，与 frontmatter 的 `name` 一致；skill 只读取自身相对路径，不依赖安装位置。

### 安装步骤
1. 克隆到上表对应目录（以 Trae CN 版为例）：
   ```powershell
   git clone https://github.com/aus-tore/co-dl.git "$env:USERPROFILE\.trae-cn\skills\co-dl"
   ```
2. **重载宿主窗口或开启新对话**（skill 列表在会话启动时注入）。
3. 对 AI 说「检测一下环境」或直接「下载个 XXX」，co-dl 会自动检测并按需补齐前置。

> 卸载：删除对应 skills 目录下的 `co-dl` 文件夹即可。

---

## 🚀 快速开始

在对话框里直接说（co-dl 会按触发词自动启用）：

```
下载个绿色版 7-Zip
```
```
下载 Notepad++ 安装版到 D 盘
```
```
装个 Python 环境
```
```
帮我下载 openai/skills 里的某个 skill
```

co-dl 会：识别明确前置并询问自动安装或仅下载 → 逐项确认官方资产、版本、大小、用途和位置 → 并行下载与校验 → 按选择顺序安装并复测，或只汇报文件与手动操作。

---

## 🔄 工作流程

```
用户请求
   │
   ▼
环境检测 + 对象分类（特殊类型先说明并确认）
   │
   ▼
读取明确前置声明 → 同一 detect 检测 → 询问自动安装或仅下载
   │
   ▼
逐项确认官方资产 / 版本 / 架构 / 大小 / 用途 / 位置
   │
   ▼
生成计划 → 风险两次确认（硬停止不可覆盖）→ WhatIf
   │
   ├─ 仅下载：缺失前置与本体并行获取 → 校验 → 汇报手动操作
   │
   └─ 自动安装：
          阶段 1：缺失前置并行“命令行下载 → 独立 co-dl 回退 → 校验”
                       → 按依赖顺序逐个安装 → 刷新 PATH 并重跑同一 detect
          阶段 2：必需前置全部通过后，本体独立下载、校验、安装
                       → 有 detect 则复测；无则明确“未进行独立安装后复测”
```

每一步失败都对应明确的降级分支，遵循「执行 → 校验 → 失败则回退修正 → 再校验」的反馈闭环，不自由发挥。详见 [SKILL.md](./SKILL.md)。

---

## 📁 目录结构

```
co-dl/
├── SKILL.md              # 模型入口：触发条件、工作流、安全红线（<500 行）
├── README.md             # 你正在看的：仓库介绍（人类可读）
├── LICENSE               # MIT 许可
├── scripts/
│   ├── check_env.ps1     # 环境检测（纯 PowerShell，输出 JSON 缓存到 %LOCALAPPDATA%\co-dl\env.json）
│   ├── setup.ps1         # 引擎自举：先下载；明确选择与二次确认后才安装
│   ├── co_dl.py          # 下载器：多线程分片 + 断点续传 + 多源切换 + SSL 系统证书
│   ├── CoDl.Runtime.psm1 # 检测、独立回退、校验、安装与复测运行库
│   ├── Invoke-CoDlPlan.ps1 # 通用计划协调器：并行获取、顺序安装、两阶段执行
│   ├── Test-CoDlPlan.ps1 # 确定性模拟回归，不真实安装
│   ├── resolve.py        # GitHub Releases 直链解析 + 资产打分筛选
│   ├── extract.py        # 解压：zip 内置 / 7z-rar 检测外部工具 / 无则提示手动
│   └── sysinfo.ps1       # 旧版系统信息（字段已被 check_env 覆盖，保留兼容）
└── references/
    ├── sources.md        # 官方/权威来源、镜像传输映射与第三方站黑名单
    ├── matching.md       # 架构匹配 / 版本选择 / 包类型偏好
    ├── orchestration.md  # 计划结构、两阶段流程、复测、风险覆盖与硬停止
    ├── setup_guide.md    # 环境安装分步引导
    └── testcases.md      # 已验证用例 / 回归清单 / 边界与安全用例
```

> **路径纪律**：所有命令中的 Python 解释器、脚本路径、下载目录、解压根目录、架构**一律来自 `check_env` 缓存**，禁止硬编码。

---

## 安全边界与可覆盖风险

默认只下载；用户明确选择自动安装后才进入安装链。以下风险第一次必须完整说明影响和人工备选，第二次用户明确回复“仍要执行”后才按对象记录并执行：

| 风险 | 规则 |
|------|------|
| 官方包无哈希 | 记录 `no_hash`，其他来源、架构和签名校验仍执行 |
| 未签名 | 记录 `unsigned`，但 `HashMismatch` 或无效签名不属于可覆盖项 |
| 未知签名者 | 记录 `unknown_signer`，签名状态必须仍为 `Valid` 并展示实际证书主题 |
| 无可靠静默参数 | 记录 `interactive_install`，显示官方安装界面，不猜参数 |
| 特殊类型官方自动操作 | skill、IDE/浏览器扩展、Docker 单独说明并两次确认，不进入普通安装链 |

覆盖不是全局放行，执行计划副本与状态会保留覆盖记录。完整契约见 [orchestration.md](./references/orchestration.md)。

## 硬停止（不可覆盖）

**即使用户回复“仍要执行”，以下情况也必须停止，不得下载后执行、不得换种方式绕过：**

- SHA-256 不匹配，或文件大小与已核实的官方声明不一致。
- Authenticode 为 `HashMismatch`、不受信任或其他无效/异常签名状态。
- 架构不兼容：x86 不得使用 x64/ARM64；ARM64 只能使用已确认的兼容回退资产。
- 来源非官方/非权威、命中第三方下载站黑名单，或把 gh-proxy 等镜像当成独立可信来源。
- 破解、盗版、绕过付费或许可机制。
- 猜测 EXE 静默参数、MSI 安装属性或其他未公开执行参数。
- 绕过 UAC、权限取消或其他系统安全机制。
- 执行第三方 skill 中未知脚本，或把 skill/扩展包当普通安装程序运行。

安装器返回 `3010` 也必须停止后续安装并提示重启；它不是可忽略警告。其他长期规则：不下载捆绑器，不把源码包当安装包，浏览器扩展只走官方商店，不用 `--insecure` 绕过证书安全。

---

## 🪟 裸环境自举

co-dl 设计为**只有 AI 对话框就能用**：不要求预装 Python。

- `check_env.ps1`（纯 PowerShell）首次运行时探测本机架构、系统、下载目录、是否有 Python/winget/7-Zip 等，结果缓存到 `%LOCALAPPDATA%\co-dl\env.json`，后续直接读缓存不重复检测。
- 检测到引擎前置缺失时，先询问自动安装还是仅下载：
  - **命令行只下载**：优先 `winget download`；失败时按架构从 `python.org` 获取官方安装包。Python 库先 `pip download`。
  - **仅下载（默认）**：报告各文件位置、用途和手动操作，不运行安装器。
  - **自动安装**：第一次完整说明无固定哈希等风险，第二次明确“仍要执行”后，运行 `setup.ps1 -AutoInstall -RiskOverrideConfirmation "仍要执行"`；安装后重跑同一 check_env 复测。
- 所有推荐资产基于安装者自身系统/架构匹配；co-dl 尚未就绪时的原生 PowerShell 下载只用于自举，不使用第三方源。

详细分步引导见 [setup_guide.md](./references/setup_guide.md)。

---

## 🛟 降级容错

| 场景 | 行为 |
|------|------|
| 环境未就绪 | 不强行下载，引导用户补齐前置（setup.ps1 / setup_guide.md） |
| 下载器调用失败 | 把官方直链返回给用户，让其在浏览器手动下载 |
| 所有候选源不可达 | 提示网络问题，返回官网下载页链接 |
| 找不到官方直链 | 返回官网首页，**绝不**提供第三方下载站链接 |
| 架构无匹配 | 说明情况，列出可用版本让用户选，不擅自下不兼容包 |
| D 盘不存在 | 绿色包解压目标回退到 `<下载目录>\<软件名>`，不强制写 D 盘 |
| 无 7z/rar 解压工具 | 提示手动解压并给出建议路径，不自动下载/安装 7-Zip |
| 解压目标非空 | 默认拒绝覆盖，需用户确认后加 `--force` |

---

## 🧪 测试与验证

既有下载器用例在 Windows 11 / Python 3.14 / 含 HTTPS 中间人网络环境下实测通过，包括：

- 多线程分片、单线程回退、**断点续传（SHA256 MATCH）**
- 多镜像源自动切换
- resolve 平台排除（osx/linux 不选）、latest 无资产回退、镜像生成
- 端到端全链路：Notepad++ 下载 + 大小校验 + Authenticode 签名 Valid
- extract 7 个分支、check_env 缓存读写、三架构直链探测（x64/arm64/x86 均 200）

新增协调器使用 `Test-CoDlPlan.ps1` 做确定性模拟回归，覆盖并行下载、独立回退、依赖顺序安装、复测、必需/可选失败、哈希硬停止和二次风险覆盖。模拟测试不真实安装，也不与上述真实下载测试混报。

完整用例与回归命令清单见 [testcases.md](./references/testcases.md)。

---

## 🤝 贡献

欢迎提 Issue 和 PR！提交前请：

1. 确保改动通过官方校验：
   ```powershell
   python skill-creator/scripts/quick_validate.py co-dl
   ```
2. 若修改了脚本，**实际执行一次**确认无语法/运行错误（PowerShell 5 下 `.ps1` 需存为 UTF-8 with BOM，否则中文乱码会破坏解析）。编排改动另运行 `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\Test-CoDlPlan.ps1`。
3. 新增/修改规则时，在 `references/testcases.md` 补充对应评测用例（评测驱动、失败优先），并区分静态、模拟与真实安装结果。

---

## 📄 许可协议

[MIT License](./LICENSE) © aus-tore

---

<div align="center">
<sub>Built with ❤️ for safe downloading · Structured per the portable <a href="https://code.claude.com/docs/en/skills">SKILL.md / Agent Skills convention</a>（SKILL.md 入口 + references 一层引用 + scripts 可执行）</sub>
</div>
