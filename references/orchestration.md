# CO-DL 前置、下载与安装编排契约

本契约适用于软件、运行时及项目本体的通用 `.exe` / `.msi` 流程。AI skill、IDE/浏览器扩展、Docker 等特殊类型按文末规则处理，不进入通用安装器执行链。

## 一、来源与计划边界

- 资产、版本和发布者只能由软件官网、官方 GitHub 仓库、官方包管理器元数据或其他权威发布渠道确认。
- `gh-proxy` 等 GitHub 代理不是官方来源，也不是可信性依据。它们只能传输已经确定的同一官方 Release 资产；官方 URL 必须排第一，下载后仍须校验。
- 前置只采信项目官方文档、机器可读清单或用户明确声明。不得从 `import`、文件名或经验猜测系统前置。未发现声明时只能说“未发现明确前置声明”，不能断言“没有前置”。
- 自动安装前必须固定确切稳定版本、兼容架构、官方页面、回退资产、用途、保存位置和检测方式。版本不得写 `latest`。
- EXE 的非空 `silentArgs` 以及 MSI 的附加公共属性必须给出厂商文档地址 `silentArgsSource`。不得猜测 `INSTALLDIR`、EXE 静默开关等参数。

## 二、对话顺序

1. 判断对象类别。特殊类型先说明类型、官方地址和官方支持的对应操作，用户同意后才继续。
2. 读取明确前置声明，用同一 `detect` 规则检查当前系统，列出已满足项、明确缺失项和无法确定项。
3. 有明确缺失前置时，询问“是否自动安装缺失前置及项目本体”。没有明确缺失前置时，直接确认本体位置，再询问下载后是否自动安装。
4. 下载前逐项展示名称、用途、版本、架构、官方来源、预计大小、保存位置；安装包另展示安装方式、权限和安装后检测。多个项目可在同一条消息中分组确认，但每项都要可辨认。
5. 命中可覆盖风险时，第一次完整说明风险、影响和备选人工操作。只有用户第二次明确回复“仍要执行”，才把对应 `overrides` 写入计划并设置 `riskOverrideConfirmation`。不得用一次笼统同意代替第二次确认。
6. 先生成 JSON 计划并运行无 `-Execute` 的 WhatIf，再按用户选择运行实际计划。WhatIf 只检测和展示，不下载、不安装、不写运行状态。

## 三、两阶段执行

### 自动安装

1. **前置获取阶段**：所有明确缺失前置并行执行“命令行仅下载 → 不支持或失败则 co-dl → 校验”。每个前置独立回退，命令行阶段不得安装。
2. **前置安装阶段**：下载全部结束后，按 `dependsOn` 的拓扑顺序逐个安装。每次安装后刷新 PATH，并重跑同一个 `command` / `registry` / `file` 检测。
3. 必需前置失败、复测失败或仍需风险确认时，不获取也不安装项目本体。可选项失败时返回 `optional_prerequisites_failed`；只有用户确认后，才以 `-AllowOptionalFailure` 继续。
4. **项目本体阶段**：必需前置全部满足且复测通过后，本体独立执行同一“命令行仅下载 → co-dl 回退 → 校验”流程，然后安装。
5. 本体有 `detect` 时执行同样的安装后复测；没有时明确输出 `retest=not_declared`，不得宣称已独立复测。
6. 任一安装器返回 `3010`，立即停止后续安装并要求重启；返回 `1223` 时按用户取消权限处理。其他非零退出码先读日志，不盲目重试。

### 仅下载

所有缺失前置和项目本体可并行获取，但绝不运行安装器。最终分别汇报文件位置、用途、官方页面、校验结果和手动操作。已满足前置标记为 `satisfied`，不重复下载。

## 四、复测的准确含义

“复测”不是检查安装器退出码，也不是看到文件存在就算成功。它指：

1. 等待已启动的安装进程结束；
2. 合并 Machine 与 User PATH，刷新当前进程环境；
3. 重新执行安装前使用的同一检测声明；
4. `command` 同时核对退出码和可选输出正则，`registry` 核对键/值，`file` 核对存在性和可选产品版本；
5. 退出码为 0 但检测仍失败，结果仍是失败。

## 五、计划结构

以下为结构示例，域名与资产不可直接执行。实际计划必须使用已核实的官方信息。

```json
{
  "schemaVersion": 1,
  "id": "contoso-app",
  "downloadDir": "C:\\Users\\Example\\Downloads",
  "autoInstall": true,
  "riskOverrideConfirmation": "仍要执行",
  "prerequisites": [
    {
      "id": "contoso-runtime",
      "version": "1.2.3",
      "purpose": "Contoso App 的官方运行时",
      "required": true,
      "dependsOn": [],
      "detect": {
        "type": "command",
        "command": "contoso-runtime",
        "arguments": ["--version"],
        "exitCodes": [0],
        "successRegex": "^1\\.2\\.3$"
      },
      "command": {
        "type": "winget",
        "id": "Contoso.Runtime",
        "version": "1.2.3",
        "fileNameRegex": "(?i)contoso.*\\.msi$"
      },
      "fallback": {
        "kind": "direct",
        "officialPage": "https://vendor.example/runtime/1.2.3",
        "officialHosts": ["vendor.example"],
        "installer": "msi",
        "silentArgs": "",
        "requireAdmin": false,
        "assets": {
          "x64": {
            "url": "https://vendor.example/runtime-1.2.3-x64.msi",
            "fileName": "runtime-1.2.3-x64.msi",
            "size": 12345678,
            "sha256": "OFFICIAL_SHA256",
            "signer": "Contoso Ltd."
          }
        }
      },
      "overrides": []
    }
  ],
  "payload": {
    "id": "contoso-app",
    "version": "4.5.6",
    "purpose": "用户请求安装的项目本体",
    "detect": {
      "type": "file",
      "path": "%LOCALAPPDATA%\\Contoso\\app.exe",
      "versionRegex": "^4\\.5\\.6"
    },
    "fallback": {
      "kind": "github",
      "officialPage": "https://github.com/contoso/app/releases/tag/v4.5.6",
      "repo": "contoso/app",
      "tag": "v4.5.6",
      "contains": "win-",
      "installer": "msi",
      "silentArgs": "",
      "hashes": { "x64": "OFFICIAL_SHA256" },
      "signer": "Contoso Ltd."
    },
    "overrides": []
  }
}
```

### 根字段

- `id`：小写 kebab-case，同时用于下载和状态子目录。
- `downloadDir`：用户确认的绝对目录。实际文件位于其下的 `<id>/<item-id>/command` 或 `co-dl` 子目录。
- `autoInstall`：必须显式为 `true` 或 `false`。
- `prerequisites`：可为空数组；`dependsOn` 只引用其他前置 ID，不允许循环。
- `payload`：有且只有一个项目本体。
- `riskOverrideConfirmation`：存在覆盖项时必须精确为“仍要执行”。执行时会复制计划以留存记录。

### 每个对象

- `id`、`version`、`purpose` 必填；`required` 默认为 `true`。
- 前置必须有 `detect`；本体可省略，但结果会明确标记未独立复测。
- `command` 目前只实现 `winget download`。其他类型或 winget 不可用、失败、产物不唯一时，独立转入 co-dl。不得改成 `winget install` 或 `choco install`。
- `fallback.kind=direct` 需要 `officialPage`、`officialHosts` 和按架构组织的 `assets`。
- `fallback.kind=github` 需要官方 `repo`、确切 `tag`，可选 `contains`、按架构冻结的 `hashes` 和预期 `signer`。
- `installer` 为 `msi`、`exe` 或 `none`。`none` 只下载，便携包后续解压由现有 `extract.py` 流程处理。
- `overrides` 只允许下表值；通用协调器不接受特殊类型或其他自定义覆盖名。

### 检测字段

- `command`：`command`、`arguments`、可选 `exitCodes`、`successRegex`。
- `registry`：仅 `HKLM:\` 或 `HKCU:\` 的 `path`，可选 `name`、`valueRegex`。
- `file`：支持环境变量的 `path`，可选 `versionRegex`。

## 六、可覆盖风险

以下情况第一次完整提示，第二次用户明确“仍要执行”后才记录并执行。覆盖只适用于对应对象，不是全局放行。

| 覆盖值 | 场景 | 执行前仍必须满足 |
|---|---|---|
| `no_hash` | 官方包没有可固定的官方 SHA-256 | 来源与架构已核实；其他签名检查仍执行 |
| `unsigned` | EXE/MSI `NotSigned` | 无 `HashMismatch` 或其他无效签名状态 |
| `unknown_signer` | 签名有效但签名者未知或与声明不符 | 状态必须为 `Valid`，用户已看到实际证书主题 |
| `interactive_install` | 官方未提供可靠静默参数，改为交互安装 | 不猜参数；向用户显示安装界面并等待结束 |

特殊 skill、IDE/浏览器扩展、Docker 的官方自动操作也需要同样的两次提示，但它们不进入通用 JSON 安装链，也不使用上述覆盖值。

## 七、硬停止（不可覆盖）

即使用户回复“仍要执行”，也不得继续：

- 下载文件 SHA-256 与官方声明不匹配。
- Authenticode 为 `HashMismatch`、不受信任或其他无效/异常签名状态。
- 文件大小与已核实的官方声明不一致，或文件完整性无法成立。
- 资产架构与当前系统不兼容；x86 不得选 x64/ARM64，ARM64 只能按声明回退到兼容资产。
- 来源非官方/非权威、命中第三方下载站黑名单，或镜像被当成独立可信来源。
- 破解、盗版、绕过付费或许可机制。
- 猜测 EXE 静默参数、安装目录属性或其他未公开执行参数。
- 绕过 UAC、权限取消或系统安全机制。
- 执行第三方 skill 中未知脚本，或把 skill/扩展包当普通安装程序运行。

`3010` 是停止并等待重启的控制结果，不是可忽略警告，也不允许借风险覆盖继续。

## 八、特殊类型

- **AI skill**：按 skill-creator 的 Install 校验与原子落位，只读 `SKILL.md` 和清单，不执行其中脚本。目标为当前产品对应的全局目录或用户明确选择的项目目录。
- **IDE 扩展**：优先官方市场。只有官方 IDE/CLI 明确支持自动安装时才可执行；否则下载 `.vsix` 后给出手动“从 VSIX 安装”操作。
- **浏览器扩展**：只引导官方商店，不直抓第三方 `.crx` / `.xpi`。
- **Docker**：说明镜像、tag、官方发布者和 `docker pull` 的影响，用户完成两次确认后才执行；不得把镜像当普通文件安装。

## 九、命令与结果

```powershell
# WhatIf：只检测和校验计划，不下载、不安装、不写运行状态
powershell -NoProfile -ExecutionPolicy Bypass -File "<skill_dir>\scripts\Invoke-CoDlPlan.ps1" -PlanPath "<plan.json>"

# 实际执行已确认计划
powershell -NoProfile -ExecutionPolicy Bypass -File "<skill_dir>\scripts\Invoke-CoDlPlan.ps1" -PlanPath "<plan.json>" -Execute

# 用户明确接受可选前置失败后继续
powershell -NoProfile -ExecutionPolicy Bypass -File "<skill_dir>\scripts\Invoke-CoDlPlan.ps1" -PlanPath "<plan.json>" -Execute -AllowOptionalFailure

# 确定性模拟回归，不真实安装
powershell -NoProfile -ExecutionPolicy Bypass -File "<skill_dir>\scripts\Test-CoDlPlan.ps1"
```

主要状态：`succeeded`、`completed_with_warnings`、`what_if`、`needs_override`、`optional_prerequisites_failed`、`needs_manual`、`reboot_required`、`cancelled`、`hard_stop`、`failed`。

运行记录位于 `%LOCALAPPDATA%\co-dl\runs\<plan-id>\status.json`，执行计划副本和日志位于同目录。汇报时必须区分静态校验、WhatIf、模拟测试和真实安装，不得相互冒充。
