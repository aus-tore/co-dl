# CO-DL 环境补齐脚本：检测缺失前置并自动/引导补齐。
# 纯 PowerShell，不依赖 Python（装 Python 这一步必须不依赖 Python）。
# 所有安装直链均按 check_env 检测到的本机系统/架构动态匹配，不写死。
#
# 调用:
#   powershell -NoProfile -ExecutionPolicy Bypass -File "<this script>"
#   powershell -NoProfile -ExecutionPolicy Bypass -File "<this script>" -DryRun   # 只打印计划，不执行
#
# 默认仅下载并汇报手动操作。-AutoInstall 仅在用户选择自动安装后使用；
# 自动执行还需 -RiskOverrideConfirmation 精确等于“仍要执行”，作为第二次风险确认记录。
# 命令行阶段只做 winget download / pip download，不做 winget install / choco install。
param(
    [switch]$DryRun,
    [switch]$AutoInstall,
    [string]$RiskOverrideConfirmation = ""
)
$ErrorActionPreference = "SilentlyContinue"

# ===================== 定位 & 读取环境检测结果 =====================
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$skillDir = (Resolve-Path (Join-Path $scriptDir "..")).Path
$checkScript = Join-Path $scriptDir "check_env.ps1"

function Get-EnvState {
    $json = & powershell -NoProfile -ExecutionPolicy Bypass -File $checkScript -Force 2>$null
    if (-not $json) { return $null }
    try { return ($json | ConvertFrom-Json) } catch { return $null }
}

function Say([string]$msg) { Write-Host "[co-dl] $msg" -ForegroundColor Cyan }
function Warn([string]$msg) { Write-Host "[co-dl] $msg" -ForegroundColor Yellow }
function Ok([string]$msg) { Write-Host "[co-dl] $msg" -ForegroundColor Green }

$envState = Get-EnvState
if (-not $envState) {
    Warn "环境检测失败，无法继续。请手动运行 check_env.ps1 排查。"
    exit 1
}

Say "========== CO-DL 环境补齐 =========="
Say "检测到你的系统：$($envState.os)（$($envState.os_version)）  架构：$($envState.arch)"
Say "当前状态：$(if ($envState.ready) {'已就绪，无需补齐 required 项'} else {'存在缺失项，开始补齐'})"
if ($envState.python) { Say "已找到 Python：$($envState.python)（$($envState.python_version)）" }

if ($envState.ready) {
    Ok "环境已齐全，co-dl 可直接使用。"
    if ($envState.missing) {
        Say "可选优化项（不影响使用）："
        foreach ($m in $envState.missing) { Say "  - $($m.item)：$($m.guide)" }
    }
    exit 0
}

# ===================== 获取最新 Python 版本（官方源） =====================
function Get-LatestPythonVersion {
    # 从 python.org 官方 FTP 目录解析版本列表，过滤 >= 3.10，降序探测安装包真实存在。
    # 预发布版本（如 3.16 尚无 amd64.exe）会因探测 404 被自动跳过。
    $versions = @()
    try {
        $page = Invoke-WebRequest -Uri "https://www.python.org/ftp/python/" -UseBasicParsing -TimeoutSec 30
        $ms = [regex]::Matches($page.Content, 'href="(\d+\.\d+\.\d+)/"')
        $set = @{}
        foreach ($m in $ms) { $set[$m.Groups[1].Value] = $true }
        $versions = $set.Keys | Where-Object {
            try { $v = [version]$_; ($v.Major -eq 3 -and $v.Minor -ge 10) } catch { $false }
        } | Sort-Object { [version]$_ } -Descending
    } catch { }
    if (-not $versions) { $versions = @("3.13.1", "3.12.8") }
    $i = 0
    foreach ($v in $versions) {
        $i++; if ($i -gt 5) { break }
        $probeUrl = "https://www.python.org/ftp/python/$v/python-$v-amd64.exe"
        try {
            $r = Invoke-WebRequest -Uri $probeUrl -Method Head -UseBasicParsing -TimeoutSec 12
            if ($r.StatusCode -eq 200) { return $v }
        } catch { }
    }
    return "3.12.8"
}

# 按架构匹配 Python 官方安装包直链（来源：python.org 官方 FTP）
function Get-PythonInstallerUrl([string]$ver, [string]$arch) {
    $base = "https://www.python.org/ftp/python/$ver"
    switch ($arch) {
        "x64"   { return @("$base/python-$ver-amd64.exe", "x64") }
        "arm64" { return @("$base/python-$ver-arm64.exe", "arm64") }
        "x86"   { return @("$base/python-$ver.exe", "x86") }
        default { return @("$base/python-$ver-amd64.exe", "x64") }
    }
}

# 按架构匹配 7-Zip 官方安装包直链（来源：7-zip.org 官方）
function Get-7ZipInstallerUrl([string]$ver, [string]$arch) {
    switch ($arch) {
        "x64"   { return "https://www.7-zip.org/a/7z$($ver -replace '\.','')-x64.exe" }
        "arm64" { return "https://www.7-zip.org/a/7z$($ver -replace '\.','')-arm64.exe" }
        "x86"   { return "https://www.7-zip.org/a/7z$($ver -replace '\.','').exe" }
        default { return "https://www.7-zip.org/a/7z$($ver -replace '\.','')-x64.exe" }
    }
}
function Get-Latest7ZipVersion {
    try {
        $page = Invoke-WebRequest -Uri "https://www.7-zip.org/download.html" -UseBasicParsing -TimeoutSec 20
        $m = [regex]::Match($page.Content, '7-Zip\s+(\d+\.\d+)')
        if ($m.Success) { return $m.Groups[1].Value }
    } catch { }
    return $null
}

# ===================== 自举确认与安装辅助 =====================
$expectedOverridePhrase = -join [char[]]@(0x4ECD, 0x8981, 0x6267, 0x884C)
$overrideConfirmed = $RiskOverrideConfirmation -ceq $expectedOverridePhrase
$bootstrapRoot = Join-Path $envState.download_dir "co-dl-bootstrap"
if ($AutoInstall -and -not $overrideConfirmed) {
    Warn "已选择自动安装，但缺少第二次风险确认。此次只下载，不运行安装器。"
}

function Install-ConfirmedPython([string]$installerPath) {
    if ($DryRun) {
        Say "[DryRun] 将校验 $installerPath；仅在 AutoInstall 与第二次风险确认均存在时安装。"
        return $false
    }
    if (-not (Test-Path -LiteralPath $installerPath -PathType Leaf)) {
        Warn "Python 安装包不存在：$installerPath"
        return $false
    }
    Say "安装包位置：$installerPath"
    Say "用途：为 co-dl 下载引擎提供 Python 3.10+ 运行环境。"
    if (-not $AutoInstall) {
        Say "当前为仅下载模式。请手动运行安装包，勾选 Add python.exe to PATH 后完成安装。"
        return $false
    }
    if (-not $overrideConfirmed) { return $false }
    $signature = Get-AuthenticodeSignature -LiteralPath $installerPath
    if ($signature.Status -eq "Valid") {
        $subject = [string]$signature.SignerCertificate.Subject
        if ($subject -notmatch [regex]::Escape("Python Software Foundation")) {
            Warn "签名有效但签名者未知：$subject。已按第二次风险确认继续评估。"
        }
    } elseif ($signature.Status -eq "NotSigned") {
        Warn "Python 安装包未签名。已记录第二次风险确认；若签名状态异常将硬停止。"
    } else {
        Warn "硬停止：Python 安装包签名无效或异常：$($signature.Status)。不得覆盖。"
        return $false
    }
    Warn "官方安装包未在本流程中固定 SHA-256；已记录 no_hash 风险覆盖。"
    Say "使用 python.org 文档化的当前用户静默参数安装，并加入 PATH。"
    Say "参数来源：https://docs.python.org/3/using/windows.html#installing-without-ui"
    $process = Start-Process -FilePath $installerPath -ArgumentList @("/quiet", "InstallAllUsers=0", "PrependPath=1") -Wait -PassThru
    if ($process.ExitCode -eq 3010) {
        Warn "安装器返回 3010：请重启后重跑自举，不继续后续安装。"
        return $false
    }
    if ($process.ExitCode -ne 0) {
        Warn "Python 安装器退出码 $($process.ExitCode)。请先查看安装日志，不盲目重试。"
        return $false
    }
    $machinePath = [Environment]::GetEnvironmentVariable("Path", "Machine")
    $userPath = [Environment]::GetEnvironmentVariable("Path", "User")
    $env:Path = (($machinePath, $userPath | Where-Object { $_ }) -join ";")
    return $true
}

# ===================== 补齐 Python =====================
$needPython = (-not $envState.python) -or (-not $envState.py_version_ok)
if ($needPython) {
    if (-not $envState.python) {
        Say "缺失：Python。将为你的 $($envState.arch) 架构匹配官方安装包。"
    } else {
        Warn "Python 版本 $($envState.python_version) 过低（需 >= 3.10）。将安装新版。"
    }

    $pythonInstaller = $null
    $pythonDownloadDir = Join-Path $bootstrapRoot "python"
    if ($envState.has_winget) {
        $wingetId = "Python.Python.3.12"
        Say "检测到 winget，先仅下载，不通过命令行安装。"
        Say "即将执行：winget download --id $wingetId -e --architecture $($envState.arch) --download-directory `"$pythonDownloadDir`""
        if (-not $DryRun) {
            New-Item -ItemType Directory -Path $pythonDownloadDir -Force | Out-Null
            & winget download --id $wingetId -e --architecture $envState.arch --download-directory $pythonDownloadDir --accept-source-agreements --accept-package-agreements --disable-interactivity
            if ($LASTEXITCODE -eq 0) {
                $downloaded = @(Get-ChildItem -LiteralPath $pythonDownloadDir -Recurse -File -Filter "*.exe" | Where-Object { $_.Length -gt 0 })
                if ($downloaded.Count -eq 1) { $pythonInstaller = $downloaded[0].FullName }
                else { Warn "winget 下载产物不唯一，改用 python.org 官方直链。" }
            } else {
                Warn "winget 下载失败（退出码 $LASTEXITCODE），改用 python.org 官方直链。"
            }
        }
    }

    # co-dl 引擎尚未就绪时，最后使用 PowerShell 原生下载完成自举；不使用第三方源。
    if (-not $pythonInstaller) {
        $pyVer = Get-LatestPythonVersion
        $urlInfo = Get-PythonInstallerUrl $pyVer $envState.arch
        $url = $urlInfo[0]
        Say "将从 python.org 官方下载匹配你架构（$($urlInfo[1])）的安装包："
        Say "  版本：Python $pyVer"
        Say "  直链：$url"
        if (-not $DryRun) { New-Item -ItemType Directory -Path $pythonDownloadDir -Force | Out-Null }
        $outFile = Join-Path $pythonDownloadDir ($url -split '/' | Select-Object -Last 1)
        $pythonInstaller = $outFile
        Say "  保存到：$outFile"
        if (-not $DryRun) {
            try {
                Invoke-WebRequest -Uri $url -OutFile $outFile -UseBasicParsing
                Ok "下载完成。"
            } catch {
                Warn "下载失败：$_。请手动打开上面的直链在浏览器下载。"
                $pythonInstaller = $null
            }
        }
    }
    if ($pythonInstaller) { [void](Install-ConfirmedPython $pythonInstaller) }
}

# ===================== 补齐 pip 库（requests / truststore） =====================
$envState2 = (Get-EnvState)   # 装完 python 后刷新一次
if ($envState2.python -and $envState2.py_version_ok) {
    $pipMissing = @()
    if (-not $envState2.has_requests) { $pipMissing += "requests" }
    if (-not $envState2.has_truststore) { $pipMissing += "truststore" }
    if ($pipMissing.Count -gt 0) {
        $pipDownloadDir = Join-Path $bootstrapRoot "pip"
        Say "缺失 Python 库：$($pipMissing -join ', ')。先通过 pip download 获取，不在下载阶段安装。"
        Say "执行：$($envState2.python) -m pip download --dest `"$pipDownloadDir`" $($pipMissing -join ' ')"
        $pipDownloadOk = $false
        if (-not $DryRun) {
            New-Item -ItemType Directory -Path $pipDownloadDir -Force | Out-Null
            & $envState2.python -m pip download --dest $pipDownloadDir @pipMissing
            $pipDownloadOk = $LASTEXITCODE -eq 0
            if (-not $pipDownloadOk) {
                Warn "pip 下载失败。可使用同一下载命令加 -i https://pypi.tuna.tsinghua.edu.cn/simple 后重试。"
            }
        }
        if ($AutoInstall -and $overrideConfirmed -and ($DryRun -or $pipDownloadOk)) {
            Warn "这些 PyPI 包未在本流程中逐轮固定 SHA-256；已记录 no_hash 风险覆盖。"
            Say "下载阶段结束，现按 AutoInstall 选择从本地下载目录安装。"
            if (-not $DryRun) {
                & $envState2.python -m pip install --no-index --find-links $pipDownloadDir @pipMissing
                if ($LASTEXITCODE -ne 0) { Warn "pip 本地安装失败（退出码 $LASTEXITCODE），请查看上方输出。" }
                else { Ok "pip 库安装完成，随后进行同一环境复测。" }
            }
        } elseif (-not $AutoInstall) {
            Say "仅下载模式：wheel 保存位置为 $pipDownloadDir。"
            Say "手动安装参考：$($envState2.python) -m pip install --no-index --find-links `"$pipDownloadDir`" $($pipMissing -join ' ')"
        }
    }
} elseif ($needPython) {
    Warn "Python 尚未安装完成，跳过库安装。装好 Python 后重跑本脚本。"
}

# ===================== 可选：7-Zip（不影响 zip 解压） =====================
$envState3 = (Get-EnvState)
$miss7z = $envState3.missing | Where-Object { $_.item -eq "7zip" }
if ($miss7z) {
    Say ""
    Say "可选：未检测到 7-Zip。.zip 可正常解压；若需解压 .7z/.rar 建议安装。"
    if ($envState3.has_winget) {
        Say "  仅下载命令（如确有需要）：winget download --id 7zip.7zip -e --download-directory `"$bootstrapRoot\7zip`""
    }
    $sevenVer = Get-Latest7ZipVersion
    if ($sevenVer) {
        $surl = Get-7ZipInstallerUrl $sevenVer $envState3.arch
        Say "  官方直链（匹配你 $($envState3.arch) 架构）：$surl"
        Say "  下载后手动双击安装即可。"
    } else {
        Say "  官方页：https://www.7-zip.org/download.html （7-zip.org 若不可达可用 winget）"
    }
}

# ===================== 重检并报告 =====================
Say ""
Say "========== 重新检测环境 =========="
$final = & powershell -NoProfile -ExecutionPolicy Bypass -File $checkScript -Force 2>$null
$finalObj = $null
try { $finalObj = ($final | ConvertFrom-Json) } catch { }
if ($finalObj) {
    if ($finalObj.ready) {
        Ok "环境已就绪！co-dl 可以使用了。"
        Ok "Python: $($finalObj.python) ($($finalObj.python_version))"
        Ok "requests: $($finalObj.has_requests)  truststore: $($finalObj.has_truststore)"
    } else {
        Warn "仍有缺失项："
        foreach ($m in $finalObj.missing) { Warn "  - [$($m.severity)] $($m.item)：$($m.guide)" }
        Warn "若刚装完 Python，可能需要打开新的终端/对话窗口刷新 PATH 后再试。"
    }
}
Say "========== 完成 =========="
if ($finalObj -and $finalObj.ready) { exit 0 }
exit 1
