# CO-DL 官方源识别规则库

> 本规则库是「安全下载」的判断依据：资产、版本和发布者只从官方或权威渠道确定，坚决拒绝第三方下载站；
> 同时针对国外源不稳定，提供同一官方资产的镜像传输映射，交给下载器按序自动切换。镜像本身不构成可信性依据。

## 目录
- 一、可信官方渠道白名单
- 二、GitHub Releases 直链解析规则
- 三、镜像加速映射（对抗国外源不稳定）
- 四、第三方下载站黑名单（坚决拒绝）
- 五、直链有效性校验（下载前必做）
- 六、AI 技能（skill）可信源
- 七、插件 / 扩展可信源
- 八、开发环境 / 运行时可信源

---

## 一、可信官方渠道白名单

只有以下来源可以用于确定官方资产。判断顺序：**官方顶级域名 > 官方 GitHub Releases > 权威软件仓库/包管理器元数据**。镜像仅可传输已经确定的同一资产，不能独立决定版本、发布者或可信性。

### 1. 官方顶级域名（最高信任）
软件自有官网的下载域名。匹配原则：链接的注册域名必须与软件官方一致。

| 软件 | 官方下载域名 |
|------|--------------|
| 7-Zip | `7-zip.org` |
| Notepad++ | `notepad-plus-plus.org` |
| VS Code | `code.visualstudio.com` |
| Python | `python.org` |
| Node.js | `nodejs.org` |
| Git | `git-scm.com` |
| VLC | `videolan.org` |
| Firefox | `mozilla.org` / `firefox.com` |
| Chrome | `google.com` / `dl.google.com` |
| 微信/QQ | `weixin.qq.com` / `im.qq.com` |
| 钉钉 | `dingtalk.com` |
| WPS | `wps.cn` / `wps.com` |
| 向日葵/ToDesk | `sunlogin.com` / `todesk.com` |
| 搜狗输入法 | `sogou.com` |

> 若软件不在表中，用 WebSearch 确认其官网域名，再取该域名下的下载链接。
> 重定向后的 CDN 主机必须能由官方文档或官方发布链确认；无法确认的未知主机一律停止，不能仅凭“跳转来自官网”放行。

### 2. 官方 GitHub Releases（高信任）
软件在 GitHub 上的官方仓库发布页。要求：
- 仓库属于软件官方组织/作者（核对 GitHub 用户名是否为官方）
- 下载链接形如 `https://github.com/<owner>/<repo>/releases/download/<tag>/<file>`
- **必须是 release 资产（`releases/download/`），不是源码 zip（`archive/` 或 `Source code`）**，除非用户明确要源码

常见官方仓库：`microsoft/vscode`、`notepad-plus-plus/notepad-plus-plus`、`git-for-windows/git`、`python/cpython`（注：cpython 只放源码，Windows 安装包在 python.org）。

### 3. 权威软件仓库与传输镜像（分角色判断）
- PyPI：`pypi.org`（官方）→ 加速镜像见下表
- npm：`registry.npmjs.org`（官方）
- winget：官方包管理器元数据可用于定位和下载，但必须核对发布者与官方资产
- 清华镜像：`mirrors.tuna.tsinghua.edu.cn`
- 华为云镜像：`mirrors.huaweicloud.com`
- 阿里云镜像：`mirrors.aliyun.com`

> 权威仓库可帮助确认包身份；镜像只用于加速，不作为独立安全来源判断。软件、版本和发布者仍以官方或权威发布链为准，下载后照常校验。

---

## 二、GitHub Releases 直链解析规则

从 GitHub release 页面拿到直链的两种方式：

1. **API（推荐，最稳定）**：
   `https://api.github.com/repos/<owner>/<repo>/releases/latest`
   返回 JSON，遍历 `assets[].browser_download_url`，按 matching.md 规则筛选文件名。
   - 未认证速率限制 60 次/小时，足够日常使用。
   - 若 API 不可达，回退到页面解析。

2. **页面解析**：抓取 `https://github.com/<owner>/<repo>/releases/latest`，
   提取所有 `href` 中含 `/releases/download/` 的链接。

拿到直链后，按「镜像加速映射」生成候选源列表，交给下载器按序切换。

---

## 三、镜像加速映射（对抗国外源不稳定）

生成候选 URL 时，**官方直链排第一位，镜像按可靠性排其后**。下载器会从第一个开始探测，不可达自动切换。gh-proxy 等不是官方下载源，只是同一官方 GitHub Release 资产的传输代理；不得用镜像页面重新选择版本或替换资产。

### GitHub Release 资产加速前缀
对 `https://github.com/.../releases/download/...` 这类原始直链，依次前缀化：

| 顺序 | 前缀模板 | 说明 |
|------|----------|------|
| 1 | （原始）`https://github.com/...` | 官方源，优先 |
| 2 | `https://gh-proxy.com/https://github.com/...` | gh-proxy，支持 Range（已验证） |
| 3 | `https://ghproxy.net/https://github.com/...` | 备选 |
| 4 | `https://mirror.ghproxy.com/https://github.com/...` | 备选 |
| 5 | `https://gh.api.99988866.xyz/https://github.com/...` | 备选 |

> 只对 `github.com` 的 release 资产做前缀加速；其它域名（如 `objects.githubusercontent.com`）同理可加前缀，但需先探测是否支持。

### PyPI 加速
- 官方：`https://pypi.org/simple/<pkg>/`（取包文件直链）
- 清华：`https://pypi.tuna.tsinghua.edu.cn/simple/<pkg>/`
- 阿里：`https://mirrors.aliyun.com/pypi/simple/<pkg>/`
- 实际下载 `.whl`/`.tar.gz` 文件时，把 `files.pythonhosted.org` 的直链作为主源，pypi 镜像站同源文件作为备源。

### 其它常见源
- `raw.githubusercontent.com`：支持 Range，可直接用，大文件可加 gh-proxy 前缀。
- `speed.cloudflare.com`：可达但忽略 Range（返回 200 全量），下载器会自动回退单线程。
- `objects.githubusercontent.com`：GitHub release 资产的实际 CDN，有时直连更快；可作主源，gh-proxy 作备源。

---

## 四、第三方下载站黑名单（坚决拒绝）

以下域名/站点的下载链接**一律不使用**，即便搜索结果排第一。它们普遍捆绑推广软件、篡改安装包、携带恶意代码。

```
download.csdn.net        # 需登录/积分，非官方
pc6.com / pc6下载站
zol.com.cn / 中关村在线下载
downza.cn / 下载啦
xiazai.zol.com.cn
crsky.com / 华军软件园
onlinedown.net / 华军
downxia.com / 当下软件园
33lc.com / 绿茶软件园
9553.cn / 9553下载
121down.com / 121下载站
mydown.com / 天极下载
down.it168.com
greenxf.com / 绿软
portablesoft.org / 便携软件（部分可信但需甄别）
```

判断口诀：**凡是域名里带 `down`、`xiazai`、`xz`、`pc`、且不是软件官方的，默认拒绝。**

---

## 五、直链有效性校验（下载前必做）

拿到候选直链后，调用下载器前用 HTTP 探测确认：
1. 返回 200 / 206（不是 404 / 403 / 重定向到登录页）
2. `Content-Type` 是二进制（`application/octet-stream`、`application/zip`、`application/x-msdownload` 等），不是 `text/html`（HTML 说明是页面不是文件）
3. 若返回 HTML，说明链接失效或被重定向到页面，放弃该源。

下载器的 `probe` 已实现连通性与 Range 支持探测；HTML 拦截在 Skill 层做（看 Content-Type）。

---

## 六、AI 技能（skill）可信源

skill 是含 `SKILL.md` 的目录（可来自 GitHub 仓库、市场或本地）。只从以下来源获取，安装前校验 frontmatter，**不执行其中脚本**。

### 白名单（按信任度排序）
1. **GitHub 官方仓库**：含 `SKILL.md` 的目录，如 `github.com/openai/skills`。用稀疏检出只拉该 skill 文件夹（同 skill-creator 的 Install 流程），不拉整个 monorepo。
2. **skills.sh 聚合市场**：`skills.sh` 上的条目 → 必须回溯到其原始 GitHub 仓库再取，**不直接**用市场页的打包下载链接。
3. **宿主官方市场**：宿主内置技能市场（如 Trae 技能市场）、VS Code Marketplace 中明确标注为 skill 的条目。
4. **本地文件夹**：用户指定的、根目录含 `SKILL.md` 的目录 → 直接复制，不走下载。

### 黑名单 / 拒绝
```
来路不明的 skill zip 网盘分享
第三方 skill 打包站 / "技能合集"下载站
要求先装"高速下载器"才能获取的 skill
```

### 校验（落位前必做）
- 根目录必须存在 `SKILL.md`，frontmatter 的 `name` 为合法 kebab-case 且与目录名一致。
- 只做读文件格式校验，**不执行** skill 内的任何脚本或代码。
- 落位：按宿主的 skills 目录约定落位，先问用户。常见全局位置 `<userHome>/.claude/skills/<name>/`（Claude Code）、`<userHome>/.trae-cn/skills/<name>/`（Trae CN 版）、`<userHome>/.trae/skills/<name>/`（Trae 国际版）；项目位置如 `<workspace>/.claude/skills/<name>/`、`<workspace>/.trae/skills/<name>/`。

---

## 七、插件 / 扩展可信源

### 白名单
| 插件类型 | 官方来源 | 获取方式 |
|----------|----------|----------|
| VS Code / Trae 扩展（.vsix） | `marketplace.visualstudio.com` | 官方 Gallery API 取 `.vsix` 直链 |
| 开源扩展镜像 | `open-vsx.org`（Open VSX） | 未上架微软市场的扩展，走其 API |
| Chrome 扩展 | `chrome.google.com/webstore` | 引导到商店页安装，**不直抓 .crx** |
| Edge 扩展 | `microsoftedge.microsoft.com/addons` | 引导到商店页安装 |
| Firefox 扩展 | `addons.mozilla.org`（AMO） | 可下 `.xpi`，仍以商店页引导为主 |

### 加速
- VS Code Marketplace 国内偏慢：用官方 API `https://marketplace.visualstudio.com/_apis/public/gallery/extensionquery` 查到 `.vsix` 直链后交给下载器。
- Open VSX（`open-vsx.org`）在国内可达性较好，可作主源。

### 黑名单 / 拒绝
```
第三方 .vsix 下载站
破解版 / 修改版扩展
非官方商店的 .crx / .xpi 直链
```

> 浏览器扩展一律引导到官方商店页安装，不直接下载扩展文件（篡改风险高）。

---

## 八、开发环境 / 运行时可信源

语言运行时、SDK、环境管理器的安装包，仍按「官方域名 > 官方 GitHub Releases > 正规镜像」判断。

### 白名单（官方域名）
| 环境 / 运行时 | 官方来源 |
|---------------|----------|
| Python | `python.org` |
| Node.js | `nodejs.org` |
| Go | `go.dev` / `golang.org` |
| Rust | `rust-lang.org`（rustup） |
| Java / OpenJDK | `adoptium.net`（Eclipse Temurin）、`oracle.com`（注意许可） |
| conda / miniconda | `anaconda.com` / `repo.anaconda.com` / `docs.conda.io` |
| uv | `github.com/astral-sh/uv`（GitHub Releases） |
| Docker 镜像 | `hub.docker.com` / `docker.io`（走 `docker pull`，非文件下载） |

### 镜像加速（仅加速，不作安全判断）
- conda：清华 `mirrors.tuna.tsinghua.edu.cn/anaconda`
- PyPI：复用第三节映射
- 各语言 runtime：若官网不可达，优先官方 GitHub Releases + gh-proxy 前缀（见第三节），不用第三方打包站

### 黑名单 / 拒绝
```
第三方修改版 runtime（"绿色版 Python" 等）
带捆绑的"开发环境全家桶"
来历不明的 SDK / 工具链安装包
```

> docker 镜像不由本 skill 下载文件；提示用户执行 `docker pull <image>`，镜像安全性以 Docker Hub 官方/验证发布者为准。

### 环境补齐：安装包一律按本机架构匹配（setup.ps1 遵循）
co-dl 首次使用时若 `check_env` 检测到前置缺失，由 `scripts/setup.ps1` 按检测到的本机 `arch` 从官方源取直链，**不写死版本号与架构后缀**：

| 环境 | 官方源 | x64 | arm64 | x86 |
|------|--------|-----|-------|-----|
| Python | `python.org` FTP `https://www.python.org/ftp/python/<ver>/` | `python-<ver>-amd64.exe` | `python-<ver>-arm64.exe` | `python-<ver>.exe` |
| 7-Zip（可选） | `7-zip.org` | `7z<ver>-x64.exe` | `7z<ver>-arm64.exe` | `7z<ver>.exe` |

- 版本号取官方源中 **≥3.10 且对应架构安装包真实存在（HTTP HEAD 返回 200）** 的最新版，自动跳过尚无安装包的预发布版本。
- 架构来自 `check_env` 检测到的本机 `PROCESSOR_ARCHITECTURE`，确保装到本机的是兼容包。

### 环境补齐：命令行只下载（Win10/11）
`check_env` 检测到 `winget` 可用时，`setup.ps1` 优先只下载，不在命令行阶段安装：

```
# Python（≥3.10，选 3.12 稳定版；目录由环境检测结果给出）
winget download --id Python.Python.3.12 -e --accept-source-agreements --accept-package-agreements --download-directory "<已确认目录>"
# 7-Zip（可选，仅 .7z/.rar 解压需要）
winget download --id 7zip.7zip -e --download-directory "<已确认目录>"
```

- winget 不可用、执行失败或产物不唯一时，回退到按架构确定的官方安装包；引擎尚未就绪时允许 PowerShell 原生自举下载，但不得使用第三方源。
- 默认仅下载并报告位置和手动操作。用户选择自动安装且第二次明确“仍要执行”后，`setup.ps1 -AutoInstall -RiskOverrideConfirmation "仍要执行"` 才运行已校验安装包。
- Python 库先 `pip download`，再根据同一自动安装选择从本地下载目录执行 pip 安装，最后重跑 check_env 复测。
