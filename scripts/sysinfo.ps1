# CO-DL 系统信息采集：输出单行 JSON，供 Skill 匹配软件架构/版本/默认下载目录
# 调用（绕过执行策略）:
#   powershell -NoProfile -ExecutionPolicy Bypass -File "<this script>"
$ErrorActionPreference = "SilentlyContinue"

# ---- 架构 ----
$procArch = $env:PROCESSOR_ARCHITECTURE
$arch = switch -Wildcard ($procArch) {
    "AMD64" { "x64" }
    "ARM64" { "ARM64" }
    "x86"   { "x86" }
    default { $procArch }
}

# ---- 操作系统 ----
$os = Get-CimInstance Win32_OperatingSystem
$caption = $os.Caption
$version = $os.Version
try { $build = [int]($os.BuildNumber) } catch { $build = 0 }
if ($caption -match "Windows 11" -or ($caption -match "Windows 10" -and $build -ge 22000)) {
    $osName = "Windows 11"
} elseif ($caption -match "Windows 10") {
    $osName = "Windows 10"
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

# ---- Python 解释器（下载器依赖） ----
$python = $null
try {
    $py = Get-Command python -ErrorAction Stop
    $python = $py.Source
} catch { }
if (-not $python) {
    $candidates = @(
        (Join-Path $env:LOCALAPPDATA "Programs\Python\Python314\python.exe"),
        (Join-Path $env:LOCALAPPDATA "Programs\Python\Python313\python.exe"),
        (Join-Path $env:LOCALAPPDATA "Programs\Python\Python312\python.exe"),
        (Join-Path $env:LOCALAPPDATA "Programs\Python\Python311\python.exe"),
        "C:\Python314\python.exe", "C:\Python313\python.exe",
        "C:\Python312\python.exe", "C:\Python311\python.exe"
    )
    foreach ($c in $candidates) {
        if (Test-Path -LiteralPath $c) { $python = $c; break }
    }
}

$result = [ordered]@{
    arch            = $arch
    os              = $osName
    os_version      = $version
    build           = $build
    download_dir    = $downloads
    d_drive_exists  = $dExists
    portable_root   = $portableRoot
    python          = $python
    userprofile     = $env:USERPROFILE
}
$result | ConvertTo-Json -Compress
