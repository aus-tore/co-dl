# CO-DL 环境补齐脚本：检测缺失前置并自动/引导补齐。
# 纯 PowerShell，不依赖 Python（装 Python 这一步必须不依赖 Python）。
# 所有安装直链均按 check_env 检测到的本机系统/架构动态匹配，不写死。
#
# 调用:
#   powershell -NoProfile -ExecutionPolicy Bypass -File "<this script>"
#   powershell -NoProfile -ExecutionPolicy Bypass -File "<this script>" -DryRun   # 只打印计划，不执行
#
# 安全红线：不自动运行任何安装包（.exe/.msi），下载后提示用户手动双击运行。
#          winget install 属于系统包管理器安装，会在告知用户后执行。
param(
    [switch]$DryRun   # 只打印将要执行的操作，不真正改动系统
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

# ===================== 补齐 Python =====================
$needPython = (-not $envState.python) -or (-not $envState.py_version_ok)
if ($needPython) {
    if (-not $envState.python) {
        Say "缺失：Python。将为你的 $($envState.arch) 架构匹配官方安装包。"
    } else {
        Warn "Python 版本 $($envState.python_version) 过低（需 >= 3.10）。将安装新版。"
    }

    if ($envState.has_winget) {
        Say "检测到 winget，优先用它安装（自动、配好 PATH）。"
        $wingetId = "Python.Python.3.12"
        Say "即将执行：winget install --id $wingetId -e --accept-source-agreements --accept-package-agreements"
        if (-not $DryRun) {
            & winget install --id $wingetId -e --accept-source-agreements --accept-package-agreements --disable-interactivity
            if ($LASTEXITCODE -ne 0) {
                Warn "winget 安装失败，回退到手动下载安装包方式。"
            } else {
                Ok "winget 安装完成。若后续仍找不到 python，请打开新的终端窗口（刷新 PATH）。"
            }
        }
    }

    # winget 不可用或失败 → 按架构从 python.org 下安装包
    if ((-not $envState.has_winget) -or ($LASTEXITCODE -ne 0)) {
        $pyVer = Get-LatestPythonVersion
        $urlInfo = Get-PythonInstallerUrl $pyVer $envState.arch
        $url = $urlInfo[0]
        Say "将从 python.org 官方下载匹配你架构（$($urlInfo[1])）的安装包："
        Say "  版本：Python $pyVer"
        Say "  直链：$url"
        $outFile = Join-Path $envState.download_dir ($url -split '/' | Select-Object -Last 1)
        Say "  保存到：$outFile"
        if (-not $DryRun) {
            try {
                Invoke-WebRequest -Uri $url -OutFile $outFile -UseBasicParsing
                Ok "下载完成。"
            } catch {
                Warn "下载失败：$_。请手动打开上面的直链在浏览器下载。"
            }
        }
        Say ""
        Say ">>> 接下来请你手动操作（只下载不自动运行是安全原则）："
        Say "  1) 打开文件夹：$($envState.download_dir)"
        Say "  2) 双击运行：$($url -split '/' | Select-Object -Last 1)"
        Say "  3) 安装界面第一页，务必勾选底部的「Add python.exe to PATH」（非常重要！）"
        Say "  4) 点击「Install Now」，等待完成，点「Close」"
        Say "  5) 完成后回到这里，我会重新检测。"
    }
}

# ===================== 补齐 pip 库（requests / truststore） =====================
$envState2 = (Get-EnvState)   # 装完 python 后刷新一次
if ($envState2.python -and $envState2.py_version_ok) {
    $pipMissing = @()
    if (-not $envState2.has_requests) { $pipMissing += "requests" }
    if (-not $envState2.has_truststore) { $pipMissing += "truststore" }
    if ($pipMissing.Count -gt 0) {
        Say "缺失 Python 库：$($pipMissing -join ', ')。将自动用 pip 安装。"
        Say "执行：$($envState2.python) -m pip install --upgrade $($pipMissing -join ' ')"
        if (-not $DryRun) {
            & $envState2.python -m pip install --upgrade @pipMissing
            if ($LASTEXITCODE -ne 0) {
                Warn "pip 安装失败，可能是网络问题。可尝试换镜像："
                Warn "  $($envState2.python) -m pip install -i https://pypi.tuna.tsinghua.edu.cn/simple $($pipMissing -join ' ')"
            } else {
                Ok "pip 库安装完成。"
            }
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
        Say "  安装命令（自行选择是否执行）：winget install --id 7zip.7zip -e"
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
