<div align="center">

# co-dl

**安全加速下载 Skill · 只下官方纯净版**

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](#-许可协议)
[![Trae Skill](https://img.shields.io/badge/Trae-Skill-00B4D8?logo=data:image/svg+xml;base64,PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAyNCAyNCI+PHBhdGggZmlsbD0iI2ZmZiIgZD0iTTEyIDJMMiA3djEwYzAgNS41IDMuOCAxMC43IDEwIDEyIDYuMi0xLjMgMTAtNi41IDEwLTEyVjdMMTIgMnoiLz48L3N2Zz4=)](https://docs.trae.cn/)
[![GitHub stars](https://img.shields.io/github/stars/aus-tore/co-dl?style=social)](https://github.com/aus-tore/co-dl/stargazers)

让 AI 对话框变成你的**官方纯净下载器**：输入软件名 → 自动找官方直链 → 多线程加速 + 断点续传 → 校验完整性与数字签名。

拒绝第三方下载站 · 拒绝捆绑推广 · 拒绝自动运行安装包

</div>

---

## 📖 目录

- [它解决什么问题](#-它解决什么问题)
- [核心特性](#-核心特性)
- [支持下载的对象](#-支持下载的对象)
- [安装](#-安装)
- [快速开始](#-快速开始)
- [工作流程](#-工作流程)
- [目录结构](#-目录结构)
- [安全红线](#-安全红线)
- [裸环境自举](#-裸环境自举)
- [降级容错](#-降级容错)
- [测试与验证](#-测试与验证)
- [贡献](#-贡献)
- [许可协议](#-许可协议)

---

## 🎯 它解决什么问题

浏览器搜软件 → 点进第三方下载站 → 下载到捆绑推广软件甚至病毒。

`co-dl` 把"找官方直链 + 加速下载 + 校验"这条链路固化成一个可复用的 Skill：**只从官方可信渠道取直链**，多线程加速并断点续传，下载后校验文件大小、哈希和数字签名，从流程上杜绝第三方站的捆绑与篡改。

---

## ✨ 核心特性

| 能力 | 说明 |
|------|------|
| 🛡️ **只取官方直链** | 官方顶级域名 > 官方 GitHub Releases > 正规镜像；第三方下载站一律进黑名单 |
| ⚡ **多线程加速** | HTTP Range 分片（默认 8 线程，每片约 1MB），不支持 Range 自动回退单线程 |
| 🔄 **断点续传** | sidecar `.tmp.meta` 记录每片进度，中断后重跑同一命令即恢复，跨进程可靠 |
| 🌐 **多镜像源自动切换** | 官方源 + gh-proxy 等镜像前缀，按序探测不可达自动切换，对抗国外源不稳定 |
| 🔐 **完整性校验** | 文件存在性 / 大小比对 / SHA256 / Authenticode 数字签名，签名异常明确警告 |
| 🖥️ **架构动态匹配** | 按检测到的本机架构（x64 / ARM64 / x86）选对应安装包，不写死版本与后缀 |
| 🧩 **绿色包自动解压** | `.zip` 零依赖内置解压；`.7z/.rar` 检测系统工具，无则提示手动（不自动下解压工具） |
| 🪟 **裸环境可自举** | 纯 PowerShell 检测 + 补齐，无 Python 也能引导到可用（winget 优先） |
| 🚫 **只下载不安装** | 绝不自动运行 `.exe/.msi`，下载后提示用户手动双击，守住安全红线 |

---

## 📦 支持下载的对象

| 类别 | 例子 | 落位方式 |
|------|------|----------|
| **桌面软件** | 7-Zip、VS Code、Notepad++、Chrome | 绿色包解压到 `PortableSoft`；安装包提示手动安装 |
| **AI 技能 skill** | GitHub 仓库中的 skill、skills.sh 条目 | 装到全局或项目 skill 目录，安装前不执行其中脚本 |
| **插件 / 扩展** | VS Code `.vsix`、浏览器扩展 | `.vsix` 提示用 IDE 安装；浏览器扩展只引导到官方商店 |
| **开发环境 / 运行时** | Python、Node、Go、JDK、conda、uv | 提示手动安装；docker 镜像走 `docker pull` |

---

## ⚙️ 安装

### 前提
- Trae IDE（CN 版，全局 skill 目录为 `~/.trae-cn/skills/`）
- Windows 10/11（PowerShell 5+）；下载加速功能需 Python ≥ 3.10 + `requests` + `truststore`（**没有也没关系，首次使用会自动引导补齐**，见[裸环境自举](#-裸环境自举)）

### 安装步骤
1. 克隆到全局 skill 目录：
   ```powershell
   git clone https://github.com/aus-tore/co-dl.git "$env:USERPROFILE\.trae-cn\skills\co-dl"
   ```
2. **重载 Trae 窗口或开启新对话**（skill 列表在会话启动时注入）。
3. 对 AI 说「检测一下环境」或直接「下载个 XXX」，co-dl 会自动检测并按需补齐前置。

> 卸载：删除 `%USERPROFILE%\.trae-cn\skills\co-dl\` 目录即可。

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

co-dl 会：确认需求与保存路径 → 检索官方直链 → 展示候选源与预计大小 → 你确认后下载 → 校验 → 按包类型收尾。

---

## 🔄 工作流程

```
用户请求
   │
   ▼
Step -1  环境检测（读缓存可跳过）── ready=false → 引导补齐前置
   │ ready
   ▼
Step 0   对象分类（软件 / skill / 插件 / 环境）
   │
   ▼
Step 1   触发确认（软件名 / 下载目录 / 解压目标 / 版本偏好）
   │
   ▼
Step 2   官方源检索（白名单 + WebSearch + GitHub API + 匹配筛选 + 安全校验）
   │
   ▼
Step 3   参数确认（版本 / 架构 / 目录 / 候选源 / 预计大小）→ 用户确认
   │
   ▼
Step 4   调用下载器（co_dl.py 多源切换 + JSON 进度）
   │
   ▼
Step 5   校验收尾（完整性校验 → 按包类型分流：解压 / 提示手动安装 / skill 落位）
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
│   ├── setup.ps1         # 环境补齐（winget 优先，失败按架构下官方安装包）
│   ├── co_dl.py          # 下载器：多线程分片 + 断点续传 + 多源切换 + SSL 系统证书
│   ├── resolve.py        # GitHub Releases 直链解析 + 资产打分筛选
│   ├── extract.py        # 解压：zip 内置 / 7z-rar 检测外部工具 / 无则提示手动
│   └── sysinfo.ps1       # 旧版系统信息（字段已被 check_env 覆盖，保留兼容）
└── references/
    ├── sources.md        # 官方源白名单 / 镜像加速映射 / 第三方下载站黑名单
    ├── matching.md       # 架构匹配 / 版本选择 / 包类型偏好
    ├── setup_guide.md    # 环境安装分步引导（只要识字就能完成）
    └── testcases.md      # 已验证用例 / 回归清单 / 边界与安全用例
```

> **路径纪律**：所有命令中的 Python 解释器、脚本路径、下载目录、解压根目录、架构**一律来自 `check_env` 缓存**，禁止硬编码。

---

## 🚫 安全红线

- ❌ 不从任何第三方下载站取链接（见 [sources.md 黑名单](./references/sources.md#四第三方下载站黑名单坚决拒绝)），即使搜索结果排第一
- ❌ 不下载带捆绑器的安装包 / "高速下载器"
- ❌ 不在未确认来源时自动运行或安装下载的文件
- ❌ 不跳过架构匹配给不兼容系统下包
- ❌ 不用 `--insecure` 除非用户明确知晓自签证书风险并同意
- ❌ 不把源码包（source/archive）当安装包给用户
- ❌ 不安装来源不在白名单的 skill；安装 skill 时不执行其中任何脚本
- ❌ 浏览器扩展只引导到官方商店，不直抓 `.crx` / `.xpi`
- ❌ 仅处理公开免费资源，不涉及破解 / 盗版 / 付费

---

## 🪟 裸环境自举

co-dl 设计为**只有 AI 对话框就能用**：不要求预装 Python。

- `check_env.ps1`（纯 PowerShell）首次运行时探测本机架构、系统、下载目录、是否有 Python/winget/7-Zip 等，结果缓存到 `%LOCALAPPDATA%\co-dl\env.json`，后续直接读缓存不重复检测。
- 检测到前置缺失时，`setup.ps1` 自动补齐：
  - **winget 优先**：`winget install --id Python.Python.3.12`（自动配 PATH，最省事）
  - **回退**：按本机架构从 `python.org` 取匹配的官方安装包直链下载到系统下载目录，提示用户手动双击（**不自动运行安装包**）
  - pip 装 `requests` / `truststore`（失败给清华镜像回退命令）
- 所有推荐安装的直链**基于安装者自身系统/架构动态匹配**，不写死版本号与后缀。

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

所有用例在 Windows 11 / Python 3.14 / 含 HTTPS 中间人网络环境下实测通过，包括：

- 多线程分片、单线程回退、**断点续传（SHA256 MATCH）**
- 多镜像源自动切换
- resolve 平台排除（osx/linux 不选）、latest 无资产回退、镜像生成
- 端到端全链路：Notepad++ 下载 + 大小校验 + Authenticode 签名 Valid
- extract 7 个分支、check_env 缓存读写、三架构直链探测（x64/arm64/x86 均 200）

完整用例与回归命令清单见 [testcases.md](./references/testcases.md)。

---

## 🤝 贡献

欢迎提 Issue 和 PR！提交前请：

1. 确保改动通过官方校验：
   ```powershell
   python skill-creator/scripts/quick_validate.py co-dl
   ```
2. 若修改了脚本，**实际执行一次**确认无语法/运行错误（PowerShell 5 下 `.ps1` 需存为 UTF-8 with BOM，否则中文乱码会破坏解析）。
3. 新增/修改规则时，在 `references/testcases.md` 补充对应评测用例（评测驱动、失败优先）。

---

## 📄 许可协议

[MIT License](./LICENSE) © aus-tore

---

<div align="center">
<sub>Built with ❤️ for safe downloading · Structured per <a href="https://docs.trae.cn/ide_best-practice-for-how-to-write-a-good-skill">Trae Skill 最佳实践</a></sub>
</div>
