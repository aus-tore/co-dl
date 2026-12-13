# CO-DL 环境检测脚本：探测 co-dl 运行所需前置，输出 JSON 并缓存。
# 纯 PowerShell，不依赖 Python —— 保证在最干净的 Windows 环境也能跑。
#
# 调用（绕过执行策略）:
#   powershell -NoProfile -ExecutionPolicy Bypass -File "<this script>"
#   powershell -NoProfile -ExecutionPolicy Bypass -File "<this script>" -Force   # 强制重检
#   powershell -NoProfile -ExecutionPolicy Bypass -File "<this script>" -Check   # 只检测不写缓存
#
# 输出：单行 JSON 到 stdout；同时写入缓存 %LOCALAPPDATA%\co-dl\env.json
# 退出码：0 ready 可直接用；1 有缺失项（仍输出 JSON，供 setup 补齐）。
param(
    [switch]$Force,   # 忽略缓存，强制重新检测
    [switch]$Check    # 只检测并打印，不写缓存（用于首次探测）
)
$ErrorActionPreference = "SilentlyContinue"

# ===================== 缓存位置 =====================
$cacheDir = Join-Path $env:LOCALAPPDATA "co-dl"
$cacheFile = Join-Path $cacheDir "env.json"

# ===================== skill 自身目录定位 =====================
# 脚本位于 <skill_dir>\scripts\ 下，上级即 skill 根目录。
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$skillDir = (Resolve-Path (Join-Path $scriptDir "..")).Path

# 若缓存存在且未强制重检，直接读缓存返回（日常不占用）。
if ((-not $Force) -and (-not $Check) -and (Test-Path -LiteralPath $cacheFile)) {
    try {
        $cached = Get-Content -LiteralPath $cacheFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($cached -and $cached.skill_dir) {
            # 缓存里的 skill_dir 若与当前不符（skill 被移动过），视为失效需重检。
            if ($cached.skill_dir -ieq $skillDir) {
                Write-Output (Get-Content -LiteralPath $cacheFile -Raw -Encoding UTF8)
                if ($cached.ready) { exit 0 } else { exit 1 }
            }
        }
    } catch { }
}

# ===================== 系统信息 =====================
$procArch = $env:PROCESSOR_ARCHITEW6432
if ([string]::IsNullOrWhiteSpace($procArch)) { $procArch = $env:PROCESSOR_ARCHITECTURE }
$arch = switch -Wildcard ($procArch) {
    "AMD64" { "x64" }
    "ARM64" { "arm64" }
    "x86"   { "x86" }
    default { $procArch.ToLower() }
}

$osObj = Get-CimInstance Win32_OperatingSystem
$caption = $osObj.Caption
try { $build = [int]($osObj.BuildNumber) } catch { $build = 0 }
if ($caption -match "Windows 11" -or ($caption -match "Windows 10" -and $build -ge 22000)) {
    $osName = "Windows 11"
} elseif ($caption -match "Windows 10") {
    $osName = "Windows 10"
} elseif ($caption -match "Windows 8") {
    $osName = "Windows 8"
} elseif ($caption -match "Windows 7") {
    $osName = "Windows 7"
} else {
    $osName = $caption
}

# ---- 默认下载目录 ----
$downloads = $null
try {
    $shell = New-Object -ComObject Shell.Application
    $downloads = $shell.NameSpace([ref]'shell:Downloads').Self.Path
} catch { }
if (-not $downloads) { $downloads = Join-Path $env:USERPROFILE "Downloads" }

# ---- D 盘 / 便携软件根目录 ----
$dExists = Test-Path -LiteralPath "D:\"
$portableRoot = $null
if ($dExists) { $portableRoot = "D:\PortableSoft" }

# ===================== Python 解释器探测 =====================
# 优先级：PATH 中的 python > py launcher 列出的 > 常见安装路径兜底。
$python = $null
$pythonVer = $null

function Test-PythonAt([string]$p) {
    if ($p -and (Test-Path -LiteralPath $p)) { return $true }
    return $false
}

# 1) PATH
try {
    $cmd = Get-Command python -ErrorAction Stop
    $python = $cmd.Source
} catch { }

# 2) py launcher（winget / 官网安装后通常自带）
if (-not (Test-PythonAt $python)) {
    try {
        $pyList = & py -0p 2>&1
        if ($LASTEXITCODE -eq 0 -and $pyList) {
            foreach ($line in $pyList) {
                if ($line -match '([A-Za-z]:\\[^\r\n]*python\.exe)') {
                    $cand = $Matches[1].Trim()
                    if (Test-PythonAt $cand) { $python = $cand; break }
                }
            }
        }
    } catch { }
}

# 3) 常见安装路径兜底（按版本从新到旧，移除硬编码 D 盘）
if (-not (Test-PythonAt $python)) {
    $candidates = @(
        (Join-Path $env:LOCALAPPDATA "Programs\Python\Python314\python.exe"),
        (Join-Path $env:LOCALAPPDATA "Programs\Python\Python313\python.exe"),
        (Join-Path $env:LOCALAPPDATA "Programs\Python\Python312\python.exe"),
        (Join-Path $env:LOCALAPPDATA "Programs\Python\Python311\python.exe"),
        "C:\Python314\python.exe", "C:\Python313\python.exe",
        "C:\Python312\python.exe", "C:\Python311\python.exe"
    )
    foreach ($c in $candidates) {
        if (Test-PythonAt $c) { $python = $c; break }
    }
}

$pyLauncher = $false
try { $null = & py --version 2>&1; if ($LASTEXITCODE -eq 0) { $pyLauncher = $true } } catch { }

# 探测 Python 版本
if (Test-PythonAt $python) {
    try {
        $v = & $python --version 2>&1
        if ($LASTEXITCODE -eq 0 -and "$v" -match '(\d+)\.(\d+)\.(\d+)') {
            $pythonVer = "$($Matches[1]).$($Matches[2]).$($Matches[3])"
        }
    } catch { }
}

# 版本是否 >= 3.10（truststore 要求 3.10+）
$pyVersionOk = $false
if ($pythonVer -and ($pythonVer -match '(\d+)\.(\d+)')) {
    $major = [int]$Matches[1]; $minor = [int]$Matches[2]
    if ($major -gt 3 -or ($major -eq 3 -and $minor -ge 10)) { $pyVersionOk = $true }
}

# ===================== 依赖库检测 =====================
$hasRequests = $false
$hasTruststore = $false
if (Test-PythonAt $python) {
    try {
        $out = & $python -c "import requests, truststore; print('ok')" 2>&1
        if ($LASTEXITCODE -eq 0 -and "$out" -match 'ok') {
            $hasRequests = $true; $hasTruststore = $true
        } else {
            # 分开检测，给出更精确的缺失项
            $r = & $python -c "import requests; print('ok')" 2>&1
            if ($LASTEXITCODE -eq 0 -and "$r" -match 'ok') { $hasRequests = $true }
            $t = & $python -c "import truststore; print('ok')" 2>&1
            if ($LASTEXITCODE -eq 0 -and "$t" -match 'ok') { $hasTruststore = $true }
        }
    } catch { }
}

# ===================== winget 检测 =====================
$hasWinget = $false
try {
    $wv = & winget --version 2>&1
    if ($LASTEXITCODE -eq 0 -and "$wv") { $hasWinget = $true }
} catch { }

# ===================== 解压工具检测 =====================
function Find-Tool([string[]]$names, [string[]]$paths) {
    foreach ($n in $names) {
        try { $c = Get-Command $n -ErrorAction Stop; if ($c) { return $c.Source } } catch { }
    }
    foreach ($p in $paths) { if (Test-Path -LiteralPath $p) { return $p } }
    return $null
}
$sevenZip = Find-Tool @("7z","7za") @(
    "C:\Program Files\7-Zip\7z.exe", "C:\Program Files (x86)\7-Zip\7z.exe"
)
$winRar = Find-Tool @("WinRAR","rar") @(
    "C:\Program Files\WinRAR\WinRAR.exe", "C:\Program Files (x86)\WinRAR\WinRAR.exe"
)
# zip 解压用 Python 内置 zipfile，不依赖外部工具，恒为可用（只要有 python）
$zipOk = (Test-PythonAt $python)

# ===================== 汇总缺失项与补齐指引 =====================
$missing = @()
if (-not (Test-PythonAt $python)) {
    $missing += [ordered]@{
        item = "python"
        severity = "required"
        guide = "未检测到 Python。运行 setup.ps1 或按 setup_guide.md 安装：优先 winget，其次从 python.org 下与本机架构匹配的安装包手动安装。"
    }
} elseif (-not $pyVersionOk) {
    $missing += [ordered]@{
        item = "python_version"
        severity = "required"
        guide = "检测到 Python $pythonVer，但 co-dl 要求 >= 3.10（truststore 依赖）。请升级或安装新版 Python。"
    }
}
if ((Test-PythonAt $python) -and $pyVersionOk -and (-not $hasRequests)) {
    $missing += [ordered]@{
        item = "requests"
        severity = "required"
        guide = "Python 缺少 requests 库。运行：python -m pip install requests（setup.ps1 会自动执行）。"
    }
}
if ((Test-PythonAt $python) -and $pyVersionOk -and (-not $hasTruststore)) {
    $missing += [ordered]@{
        item = "truststore"
        severity = "required"
        guide = "Python 缺少 truststore 库。运行：python -m pip install truststore（setup.ps1 会自动执行）。"
    }
}
if (-not $zipOk) {
    # zip 解压依赖 Python，Python 缺失时已在上面报过，这里不重复
}
if (-not $sevenZip) {
    $missing += [ordered]@{
        item = "7zip"
        severity = "optional"
        guide = "未检测到 7-Zip。.zip 可正常解压，但 .7z/.rar 需手动解压。可选安装：7-zip.org 官方（与本机架构匹配）。"
    }
}

$ready = ($missing | Where-Object { $_.severity -eq "required" }).Count -eq 0

# ===================== 构造结果 =====================
$result = [ordered]@{
    skill_dir       = $skillDir
    checked_at      = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
    arch            = $arch
    os              = $osName
    os_version      = $osObj.Version
    build           = $build
    download_dir    = $downloads
    d_drive_exists  = $dExists
    portable_root   = $portableRoot
    userprofile     = $env:USERPROFILE
    python          = $(if (Test-PythonAt $python) { $python } else { $null })
    python_version  = $pythonVer
    py_launcher     = $pyLauncher
    py_version_ok   = $pyVersionOk
    has_requests    = $hasRequests
    has_truststore  = $hasTruststore
    has_winget      = $hasWinget
    zip_ok          = $zipOk
    seven_zip       = $sevenZip
    winrar          = $winRar
    ready           = $ready
    missing         = $missing
}

$json = $result | ConvertTo-Json -Compress -Depth 6

# 写缓存（-Check 模式不写）
if (-not $Check) {
    if (-not (Test-Path -LiteralPath $cacheDir)) {
        New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null
    }
    $json | Out-File -LiteralPath $cacheFile -Encoding UTF8
}

Write-Output $json
if ($ready) { exit 0 } else { exit 1 }
