Set-StrictMode -Version 2.0
$script:LogFile = $null

function Get-Value($InputObject, [string]$Name) {
    if ($null -eq $InputObject) { return $null }
    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $property) { return $null }
    return $property.Value
}

function Get-NativeArchitecture {
    $value = $env:PROCESSOR_ARCHITEW6432
    if ([string]::IsNullOrWhiteSpace($value)) { $value = $env:PROCESSOR_ARCHITECTURE }
    switch ($value.ToUpperInvariant()) {
        "AMD64" { return "x64" }
        "ARM64" { return "arm64" }
        "X86" { return "x86" }
        default { throw "Unsupported Windows architecture: $value" }
    }
}

function Get-RiskOverridePhrase {
    return -join [char[]]@(0x4ECD, 0x8981, 0x6267, 0x884C)
}

function Set-CoDlLogContext([string]$Path) {
    $script:LogFile = $Path
}

function Write-CoDlLog([string]$Message) {
    $line = "[{0}] {1}" -f [DateTime]::Now.ToString("yyyy-MM-dd HH:mm:ss"), $Message
    Write-Host $line
    if ($script:LogFile -and (Test-Path -LiteralPath (Split-Path -Parent $script:LogFile) -PathType Container)) {
        Add-Content -LiteralPath $script:LogFile -Value $line -Encoding UTF8
    }
}

function Update-ProcessPath {
    $machine = [Environment]::GetEnvironmentVariable("Path", "Machine")
    $user = [Environment]::GetEnvironmentVariable("Path", "User")
    $env:Path = (($machine, $user | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) -join ";")
}

function Resolve-CommandPath([string]$Command) {
    if ([IO.Path]::IsPathRooted($Command) -and (Test-Path -LiteralPath $Command -PathType Leaf)) { return $Command }
    $resolved = Get-Command $Command -ErrorAction SilentlyContinue
    if ($resolved) {
        if ($resolved.Source) { return $resolved.Source }
        if ($resolved.Path) { return $resolved.Path }
    }
    return $null
}

function Quote-ProcessArgument([string]$Value) {
    if ($Value.Length -gt 0 -and $Value -notmatch '[\s"]') { return $Value }
    $result = '"'
    $slashes = 0
    for ($index = 0; $index -lt $Value.Length; $index++) {
        $character = $Value[$index]
        if ($character -eq "\") { $slashes++; continue }
        if ($character -eq '"') {
            $result += ("\" * ($slashes * 2 + 1)) + '"'
            $slashes = 0
            continue
        }
        if ($slashes -gt 0) { $result += ("\" * $slashes); $slashes = 0 }
        $result += $character
    }
    $result += ("\" * ($slashes * 2)) + '"'
    return $result
}

function Join-ProcessArguments([string[]]$Arguments) {
    return (($Arguments | ForEach-Object { Quote-ProcessArgument ([string]$_) }) -join " ")
}

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Invoke-NativeProcess {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [string[]]$Arguments = @(),
        [string]$ExtraArguments = "",
        [Parameter(Mandatory = $true)][string]$LogBase,
        [switch]$Elevate,
        [switch]$Interactive
    )
    $argumentText = Join-ProcessArguments $Arguments
    if (-not [string]::IsNullOrWhiteSpace($ExtraArguments)) { $argumentText = ($argumentText + " " + $ExtraArguments).Trim() }
    Write-CoDlLog "Execute: $FilePath $argumentText"
    try {
        if ($Interactive) {
            if ($Elevate -and -not (Test-IsAdministrator)) {
                $process = Start-Process -FilePath $FilePath -ArgumentList $argumentText -Verb RunAs -Wait -PassThru
            } else {
                $process = Start-Process -FilePath $FilePath -ArgumentList $argumentText -Wait -PassThru
            }
        } elseif ($Elevate -and -not (Test-IsAdministrator)) {
            $process = Start-Process -FilePath $FilePath -ArgumentList $argumentText -Verb RunAs -Wait -PassThru
        } else {
            $stdout = $LogBase + ".out.log"
            $stderr = $LogBase + ".err.log"
            $process = Start-Process -FilePath $FilePath -ArgumentList $argumentText -Wait -PassThru -WindowStyle Hidden -RedirectStandardOutput $stdout -RedirectStandardError $stderr
            if (Test-Path -LiteralPath $stdout) { Get-Content -LiteralPath $stdout -ErrorAction SilentlyContinue | Add-Content -LiteralPath ($LogBase + ".log") -Encoding UTF8 }
            if (Test-Path -LiteralPath $stderr) { Get-Content -LiteralPath $stderr -ErrorAction SilentlyContinue | Add-Content -LiteralPath ($LogBase + ".log") -Encoding UTF8 }
        }
        Write-CoDlLog "ExitCode=$($process.ExitCode) FilePath=$FilePath"
        return $process.ExitCode
    } catch {
        Write-CoDlLog "Process launch failed: $($_.Exception.Message)"
        if ($Elevate) { return 1223 }
        throw
    }
}

function Test-CommandDetection($Detect) {
    $command = Resolve-CommandPath ([string](Get-Value $Detect "command"))
    if (-not $command) { Write-CoDlLog "Detection command not found: $(Get-Value $Detect 'command')"; return $false }
    $argumentsValue = Get-Value $Detect "arguments"
    $arguments = @()
    if ($null -ne $argumentsValue) { $arguments = @($argumentsValue) | ForEach-Object { [string]$_ } }
    $startInfo = New-Object Diagnostics.ProcessStartInfo
    $startInfo.FileName = $command
    $startInfo.Arguments = Join-ProcessArguments $arguments
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $process = New-Object Diagnostics.Process
    $process.StartInfo = $startInfo
    try {
        [void]$process.Start()
        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit(15000)) {
            $process.Kill()
            Write-CoDlLog "Detection command timed out: $command"
            return $false
        }
        $output = ($stdoutTask.Result + "`n" + $stderrTask.Result)
        $exitCodes = @(0)
        if ($null -ne (Get-Value $Detect "exitCodes")) { $exitCodes = @((Get-Value $Detect "exitCodes")) }
        if ($exitCodes -notcontains $process.ExitCode) { return $false }
        $regex = Get-Value $Detect "successRegex"
        if ($null -ne $regex -and $output -notmatch [string]$regex) { return $false }
        return $true
    } catch {
        Write-CoDlLog "Detection command failed: $($_.Exception.Message)"
        return $false
    } finally {
        $process.Dispose()
    }
}

function Test-Detection($Detect) {
    if ($null -eq $Detect) { throw "A detection declaration is required." }
    Update-ProcessPath
    $type = [string](Get-Value $Detect "type")
    if ($type -eq "command") { return Test-CommandDetection $Detect }
    if ($type -eq "registry") {
        $path = [string](Get-Value $Detect "path")
        if ($path -notmatch "^(HKLM|HKCU):\\") { throw "Registry detection only supports HKLM or HKCU paths." }
        if (-not (Test-Path -LiteralPath $path)) { return $false }
        $name = Get-Value $Detect "name"
        if ($null -eq $name) { return $true }
        try {
            $data = Get-ItemPropertyValue -LiteralPath $path -Name ([string]$name) -ErrorAction Stop
            $regex = Get-Value $Detect "valueRegex"
            return ($null -eq $regex -or [string]$data -match [string]$regex)
        } catch { return $false }
    }
    if ($type -eq "file") {
        $path = [Environment]::ExpandEnvironmentVariables([string](Get-Value $Detect "path"))
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $false }
        $regex = Get-Value $Detect "versionRegex"
        if ($null -eq $regex) { return $true }
        return ((Get-Item -LiteralPath $path).VersionInfo.ProductVersion -match [string]$regex)
    }
    throw "Unsupported detection type: $type"
}

function Initialize-CoDlEnvironment([string]$SkillDir, [string]$Architecture) {
    $cachePath = Join-Path $env:LOCALAPPDATA "co-dl\env.json"
    $cached = $null
    if (Test-Path -LiteralPath $cachePath) {
        try { $cached = Get-Content -LiteralPath $cachePath -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $cached = $null }
    }
    $valid = $false
    if ($null -ne $cached -and $cached.ready -and $cached.arch -eq $Architecture) {
        $downloader = Join-Path ([string]$cached.skill_dir) "scripts\co_dl.py"
        $valid = (Test-Path -LiteralPath ([string]$cached.python) -PathType Leaf) -and (Test-Path -LiteralPath $downloader -PathType Leaf)
    }
    if ($valid) { return $cached }
    $check = Join-Path $SkillDir "scripts\check_env.ps1"
    $powerShell = Join-Path $PSHOME "powershell.exe"
    $json = & $powerShell -NoProfile -ExecutionPolicy Bypass -File $check -Force 2>$null
    try { $state = ($json -join "`n") | ConvertFrom-Json } catch { throw "co-dl environment detection did not return valid JSON." }
    if (-not $state.ready) {
        $missing = @($state.missing | ForEach-Object { $_.item }) -join ", "
        throw "co-dl is not ready ($missing). Complete the confirmed bootstrap flow, then rerun the plan."
    }
    return $state
}

function Select-DirectAsset($Fallback, [string]$TargetArchitecture) {
    $assets = Get-Value $Fallback "assets"
    if ($null -eq $assets) { throw "HARD_STOP: No direct assets are declared." }
    $order = @($TargetArchitecture)
    if ($TargetArchitecture -eq "x64") { $order += "x86" }
    if ($TargetArchitecture -eq "arm64") { $order += @("x64", "x86") }
    foreach ($candidate in $order) {
        $property = $assets.PSObject.Properties[$candidate]
        if ($null -ne $property) { return [pscustomobject]@{ Architecture = $candidate; Asset = $property.Value } }
    }
    return $null
}

function Get-MirrorUrls([string]$Url) {
    if ($Url -match "^https://github\.com/.+/releases/download/") {
        return @($Url, "https://gh-proxy.com/$Url", "https://ghproxy.net/$Url", "https://mirror.ghproxy.com/$Url", "https://gh.api.99988866.xyz/$Url")
    }
    return @($Url)
}

function Get-ArchitectureFromFileName([string]$Name) {
    $lower = $Name.ToLowerInvariant()
    if ($lower -match "arm64|aarch64") { return "arm64" }
    if ($lower -match "x86_64|x64|win64|amd64|64-bit|64bit") { return "x64" }
    if ($lower -match "win32|32-bit|32bit|i386|i686|(?<!_)x86(?!_64|-64)") { return "x86" }
    return "generic"
}

function Test-HostMatch([string]$HostName, [string[]]$AllowedHosts) {
    foreach ($allowed in $AllowedHosts) {
        $normalized = ([string]$allowed).Trim().ToLowerInvariant()
        if ($HostName -eq $normalized -or $HostName.EndsWith("." + $normalized)) { return $true }
    }
    return $false
}

function Assert-OfficialUrl([string]$Url, [string[]]$OfficialHosts) {
    foreach ($allowed in $OfficialHosts) {
        $normalized = ([string]$allowed).Trim().ToLowerInvariant()
        $labels = $normalized.Split(".")
        if ($normalized.Length -gt 253 -or $labels.Count -lt 2) { throw "HARD_STOP: Invalid official host declaration: $normalized" }
        foreach ($label in $labels) {
            if ($label -notmatch "^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$") { throw "HARD_STOP: Invalid official host declaration: $normalized" }
        }
    }
    $uri = $null
    if (-not [Uri]::TryCreate($Url, [UriKind]::Absolute, [ref]$uri) -or $uri.Scheme -ne "https") {
        throw "HARD_STOP: Only absolute HTTPS official asset URLs are allowed: $Url"
    }
    if (-not [string]::IsNullOrWhiteSpace($uri.UserInfo)) { throw "HARD_STOP: Credentials in asset URLs are not allowed." }
    $hostName = $uri.Host.ToLowerInvariant()
    $blacklist = @("download.csdn.net", "pc6.com", "zol.com.cn", "downza.cn", "crsky.com", "onlinedown.net", "downxia.com", "33lc.com", "9553.cn", "121down.com", "mydown.com", "down.it168.com", "greenxf.com", "portablesoft.org")
    if (Test-HostMatch $hostName $blacklist) { throw "HARD_STOP: Blacklisted download source: $hostName" }
    if (-not (Test-HostMatch $hostName $OfficialHosts)) { throw "HARD_STOP: Asset host is not an approved official host: $hostName" }
    return $uri
}

function Get-FallbackDescriptor($Item, $CoDlEnvironment, [string]$Architecture, [string]$LogDirectory) {
    $fallback = Get-Value $Item "fallback"
    if ($null -eq $fallback) { throw "HARD_STOP: No official fallback is declared for $(Get-Value $Item 'id')." }
    $kind = [string](Get-Value $fallback "kind")
    $urls = @()
    $fileName = $null
    $expectedHash = $null
    $expectedSize = 0
    $signer = Get-Value $fallback "signer"
    $officialPage = [string](Get-Value $fallback "officialPage")
    if ($kind -eq "direct") {
        $officialHosts = @((Get-Value $fallback "officialHosts") | ForEach-Object { [string]$_ })
        if ($officialHosts.Count -eq 0) { throw "HARD_STOP: direct fallback requires officialHosts." }
        [void](Assert-OfficialUrl $officialPage $officialHosts)
        $selected = Select-DirectAsset $fallback $Architecture
        if ($null -eq $selected) { throw "HARD_STOP: No compatible $Architecture asset is declared for $(Get-Value $Item 'id')." }
        $asset = $selected.Asset
        $url = [string](Get-Value $asset "url")
        [void](Assert-OfficialUrl $url $officialHosts)
        $urls = Get-MirrorUrls $url
        $fileName = Get-Value $asset "fileName"
        if ($null -eq $fileName) { $fileName = [Uri]::UnescapeDataString(([Uri]$url).Segments[-1]) }
        $expectedHash = Get-Value $asset "sha256"
        if ($null -ne (Get-Value $asset "size")) { $expectedSize = [int64](Get-Value $asset "size") }
        $assetSigner = Get-Value $asset "signer"
        if ($null -ne $assetSigner) { $signer = $assetSigner }
    } elseif ($kind -eq "github") {
        $repo = [string](Get-Value $fallback "repo")
        [void](Assert-OfficialUrl $officialPage @("github.com"))
        if ($officialPage -notmatch ("^https://github\.com/" + [regex]::Escape($repo) + "/releases/")) { throw "HARD_STOP: officialPage must identify the same official GitHub repository release." }
        $resolver = Join-Path ([string]$CoDlEnvironment.skill_dir) "scripts\resolve.py"
        $arguments = @($resolver, "--repo", $repo, "--arch", $Architecture, "--version", [string](Get-Value $fallback "tag"))
        $contains = Get-Value $fallback "contains"
        if ($null -ne $contains) { $arguments += @("--contains", [string]$contains) }
        $errorFile = Join-Path $LogDirectory "$(Get-Value $Item 'id')-resolve.err.log"
        $jsonLines = & ([string]$CoDlEnvironment.python) @arguments 2>$errorFile
        $code = $LASTEXITCODE
        if ($code -ne 0) { throw "co-dl resolve failed with exit code $code. See $errorFile" }
        $resolved = ($jsonLines -join "`n") | ConvertFrom-Json
        if ($null -eq $resolved.selected) { throw "HARD_STOP: No compatible $Architecture asset was found for $repo." }
        $officialUrl = [string]$resolved.selected.url
        [void](Assert-OfficialUrl $officialUrl @("github.com"))
        if ($officialUrl -notmatch "^https://github\.com/.+/releases/download/") { throw "HARD_STOP: The selected GitHub URL is not a release asset." }
        $assetArchitecture = Get-ArchitectureFromFileName ([string]$resolved.selected.name)
        $allowedArchitectures = @($Architecture, "generic")
        if ($Architecture -eq "x64") { $allowedArchitectures += "x86" }
        if ($Architecture -eq "arm64") { $allowedArchitectures += @("x64", "x86") }
        if ($allowedArchitectures -notcontains $assetArchitecture) { throw "HARD_STOP: The selected asset architecture $assetArchitecture is incompatible with $Architecture." }
        $urls = Get-MirrorUrls $officialUrl
        $fileName = [string]$resolved.selected.name
        $expectedSize = [int64]$resolved.selected.size
        $hashes = Get-Value $fallback "hashes"
        if ($null -ne $hashes) {
            $hashProperty = $hashes.PSObject.Properties[$assetArchitecture]
            if ($null -eq $hashProperty) { $hashProperty = $hashes.PSObject.Properties[$Architecture] }
            if ($null -ne $hashProperty) { $expectedHash = [string]$hashProperty.Value }
        }
    } else {
        throw "HARD_STOP: Unsupported fallback kind: $kind"
    }
    if ([string]::IsNullOrWhiteSpace([string]$fileName) -or [string]$fileName -in @(".", "..") -or [string]$fileName -match '[\\/:*?"<>|]' -or [IO.Path]::GetFileName([string]$fileName) -ne [string]$fileName) {
        throw "HARD_STOP: Asset fileName must be a plain file name without path segments."
    }
    if (-not [string]::IsNullOrWhiteSpace([string]$expectedHash) -and [string]$expectedHash -notmatch "^[0-9A-Fa-f]{64}$") {
        throw "HARD_STOP: The declared SHA-256 must contain exactly 64 hexadecimal characters."
    }
    return [pscustomobject]@{
        Urls = $urls
        FileName = [string]$fileName
        ExpectedHash = $expectedHash
        ExpectedSize = $expectedSize
        Signer = $signer
        Installer = [string](Get-Value $fallback "installer")
        SilentArgs = [string](Get-Value $fallback "silentArgs")
        SilentArgsSource = [string](Get-Value $fallback "silentArgsSource")
        OfficialPage = $officialPage
        RequireAdmin = ((Get-Value $fallback "requireAdmin") -eq $true -or (Get-Value $Item "requireAdmin") -eq $true)
    }
}

function Invoke-WingetDownload($Item, $Descriptor, [string]$Directory, [string]$Architecture, [string]$LogBase) {
    $commandSpec = Get-Value $Item "command"
    if ($null -eq $commandSpec -or (Get-Value $commandSpec "type") -ne "winget") { return $null }
    $command = Resolve-CommandPath "winget.exe"
    if (-not $command) { Write-CoDlLog "winget is unavailable; co-dl fallback is next."; return $null }
    New-Item -ItemType Directory -Path $Directory -Force | Out-Null
    $before = @{}
    Get-ChildItem -LiteralPath $Directory -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object { $before[$_.FullName] = $true }
    $arguments = @("download", "--id", [string](Get-Value $commandSpec "id"), "-e", "--version", [string](Get-Value $commandSpec "version"), "--architecture", $Architecture, "--download-directory", $Directory, "--accept-source-agreements", "--accept-package-agreements", "--disable-interactivity")
    $code = Invoke-NativeProcess -FilePath $command -Arguments $arguments -LogBase $LogBase
    if ($code -ne 0) { throw "winget download failed with exit code $code; co-dl fallback is next." }
    $newFiles = @(Get-ChildItem -LiteralPath $Directory -Recurse -File | Where-Object { -not $before.ContainsKey($_.FullName) -and $_.Length -gt 0 })
    if ($newFiles.Count -ne 1 -and $Descriptor.FileName) {
        $newFiles = @($newFiles | Where-Object { $_.Name -eq $Descriptor.FileName })
    }
    $nameRegex = Get-Value $commandSpec "fileNameRegex"
    if ($newFiles.Count -ne 1 -and $nameRegex) {
        $newFiles = @($newFiles | Where-Object { $_.Name -match [string]$nameRegex })
    }
    if ($newFiles.Count -ne 1) { throw "winget download produced an ambiguous file set; co-dl fallback is next." }
    return $newFiles[0].FullName
}

function Invoke-CoDlDownload($Item, $Descriptor, $CoDlEnvironment, [string]$Directory, [string]$LogBase) {
    New-Item -ItemType Directory -Path $Directory -Force | Out-Null
    $downloader = Join-Path ([string]$CoDlEnvironment.skill_dir) "scripts\co_dl.py"
    $arguments = @("-u", $downloader, "--out", $Directory, "--name", [string]$Descriptor.FileName, "--threads", "8", "--json")
    foreach ($url in $Descriptor.Urls) { $arguments += @("--url", [string]$url) }
    Write-CoDlLog "Starting co-dl download for $(Get-Value $Item 'id'). Official asset: $($Descriptor.Urls[0])"
    $lines = & ([string]$CoDlEnvironment.python) @arguments 2>&1
    $code = $LASTEXITCODE
    $lines | ForEach-Object { Add-Content -LiteralPath ($LogBase + ".log") -Value ([string]$_) -Encoding UTF8 }
    $done = $null
    foreach ($line in $lines) {
        try {
            $event = ([string]$line) | ConvertFrom-Json
            if ($event.type -eq "done") { $done = $event }
        } catch { }
    }
    if ($code -ne 0 -or $null -eq $done) { throw "co-dl download failed with exit code $code. Official page: $($Descriptor.OfficialPage)" }
    if ($done.skipped -eq $true -and [string]::IsNullOrWhiteSpace([string]$Descriptor.ExpectedHash)) {
        throw "co-dl cannot authorize reuse of an existing same-name file without an official SHA-256: $($done.path)"
    }
    if (-not (Test-Path -LiteralPath ([string]$done.path) -PathType Leaf)) { throw "co-dl reported done but the file is missing." }
    return [string]$done.path
}

function Assert-DownloadIntegrity {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)]$Descriptor,
        [bool]$AutoInstall,
        [string[]]$Overrides = @(),
        [bool]$OverridesConfirmed = $false
    )
    $file = Get-Item -LiteralPath $Path -ErrorAction Stop
    if ($Descriptor.ExpectedSize -gt 0 -and $file.Length -ne $Descriptor.ExpectedSize) { throw "HARD_STOP: Downloaded size mismatch for $($file.Name)." }
    $actualHash = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
    if (-not [string]::IsNullOrWhiteSpace([string]$Descriptor.ExpectedHash) -and $actualHash -ine [string]$Descriptor.ExpectedHash) {
        throw "HARD_STOP: SHA-256 mismatch for $($file.Name). Expected $($Descriptor.ExpectedHash), got $actualHash."
    }
    $extension = [IO.Path]::GetExtension($file.FullName).ToLowerInvariant()
    $signatureStatus = "not_applicable"
    $signerSubject = ""
    if ($extension -in @(".exe", ".msi")) {
        $signature = Get-AuthenticodeSignature -LiteralPath $file.FullName
        $signatureStatus = [string]$signature.Status
        if ($signature.SignerCertificate) { $signerSubject = [string]$signature.SignerCertificate.Subject }
        if ($signature.Status -notin @("Valid", "NotSigned")) { throw "HARD_STOP: Authenticode validation failed for $($file.Name): $($signature.Status)." }
    }
    $requiresExecution = $AutoInstall -and $Descriptor.Installer -in @("exe", "msi")
    $neededOverrides = @()
    if ($requiresExecution) {
        if ([string]::IsNullOrWhiteSpace([string]$Descriptor.ExpectedHash)) { $neededOverrides += "no_hash" }
        if ($extension -in @(".exe", ".msi")) {
            if ($signatureStatus -eq "NotSigned") { $neededOverrides += "unsigned" }
            if ($signatureStatus -eq "Valid" -and -not [string]::IsNullOrWhiteSpace([string]$Descriptor.Signer) -and $signerSubject -notmatch [regex]::Escape([string]$Descriptor.Signer)) { $neededOverrides += "unknown_signer" }
            if ($signatureStatus -eq "Valid" -and [string]::IsNullOrWhiteSpace([string]$Descriptor.Signer) -and [string]::IsNullOrWhiteSpace([string]$Descriptor.ExpectedHash)) { $neededOverrides += "unknown_signer" }
        }
        if ($Descriptor.Installer -eq "exe" -and [string]::IsNullOrWhiteSpace([string]$Descriptor.SilentArgs)) { $neededOverrides += "interactive_install" }
    }
    $missingOverrides = @($neededOverrides | Where-Object { $Overrides -notcontains $_ -or -not $OverridesConfirmed } | Select-Object -Unique)
    $appliedOverrides = @($neededOverrides | Where-Object { $Overrides -contains $_ -and $OverridesConfirmed } | Select-Object -Unique)
    if ($missingOverrides.Count -gt 0) { Write-CoDlLog "Execution is pending risk overrides for $($file.Name): $($missingOverrides -join ', ')" }
    else { Write-CoDlLog "Integrity validation passed for $($file.Name)." }
    return [pscustomobject]@{
        Path = $file.FullName
        ActualHash = $actualHash
        SignatureStatus = $signatureStatus
        SignerSubject = $signerSubject
        NeededOverrides = @($neededOverrides | Select-Object -Unique)
        MissingOverrides = $missingOverrides
        AppliedOverrides = $appliedOverrides
        ReadyToInstall = ($missingOverrides.Count -eq 0)
    }
}

function Invoke-CoDlAcquisition {
    param(
        [Parameter(Mandatory = $true)]$Item,
        [Parameter(Mandatory = $true)]$CoDlEnvironment,
        [Parameter(Mandatory = $true)][string]$Architecture,
        [Parameter(Mandatory = $true)][string]$DownloadRoot,
        [Parameter(Mandatory = $true)][string]$LogDirectory,
        [bool]$AutoInstall,
        [string[]]$Overrides = @(),
        [bool]$OverridesConfirmed = $false
    )
    $id = [string](Get-Value $Item "id")
    $itemDirectory = Join-Path $DownloadRoot $id
    $descriptor = Get-FallbackDescriptor $Item $CoDlEnvironment $Architecture $LogDirectory
    $path = $null
    $source = $null
    $commandError = $null
    if ($null -ne (Get-Value $Item "command")) {
        try {
            $path = Invoke-WingetDownload $Item $descriptor (Join-Path $itemDirectory "command") $Architecture (Join-Path $LogDirectory "$id-command")
            if ($path) { $source = "command" }
        } catch {
            if ($_.Exception.Message.StartsWith("HARD_STOP:")) { throw }
            $commandError = $_.Exception.Message
            Write-CoDlLog $commandError
        }
    }
    if (-not $path) {
        $path = Invoke-CoDlDownload $Item $descriptor $CoDlEnvironment (Join-Path $itemDirectory "co-dl") (Join-Path $LogDirectory "$id-co-dl")
        $source = "co-dl"
    }
    $validation = Assert-DownloadIntegrity -Path $path -Descriptor $descriptor -AutoInstall $AutoInstall -Overrides $Overrides -OverridesConfirmed $OverridesConfirmed
    return [pscustomobject]@{
        Id = $id
        Source = $source
        CommandError = $commandError
        Path = $validation.Path
        ActualHash = $validation.ActualHash
        SignatureStatus = $validation.SignatureStatus
        SignerSubject = $validation.SignerSubject
        NeededOverrides = $validation.NeededOverrides
        MissingOverrides = $validation.MissingOverrides
        AppliedOverrides = $validation.AppliedOverrides
        ReadyToInstall = $validation.ReadyToInstall
        Descriptor = $descriptor
        OfficialPage = $descriptor.OfficialPage
    }
}

function Invoke-PackageInstaller {
    param(
        [Parameter(Mandatory = $true)]$Descriptor,
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$LogBase,
        [string[]]$Overrides = @(),
        [bool]$OverridesConfirmed = $false
    )
    $kind = [string]$Descriptor.Installer
    if ($kind -eq "none") { return 0 }
    if ($kind -eq "msi") {
        $installer = Join-Path $env:SystemRoot "System32\msiexec.exe"
        $arguments = @("/i", $Path, "/qn", "/norestart", "/L*v", ($LogBase + "-msi.log"))
        return Invoke-NativeProcess -FilePath $installer -Arguments $arguments -ExtraArguments ([string]$Descriptor.SilentArgs) -LogBase $LogBase -Elevate:$Descriptor.RequireAdmin
    }
    if ($kind -eq "exe") {
        $interactive = [string]::IsNullOrWhiteSpace([string]$Descriptor.SilentArgs)
        if ($interactive -and ($Overrides -notcontains "interactive_install" -or -not $OverridesConfirmed)) {
            throw "Interactive EXE installation requires the recorded interactive_install override."
        }
        return Invoke-NativeProcess -FilePath $Path -ExtraArguments ([string]$Descriptor.SilentArgs) -LogBase $LogBase -Elevate:$Descriptor.RequireAdmin -Interactive:$interactive
    }
    throw "HARD_STOP: Unsupported installer kind: $kind"
}

Export-ModuleMember -Function @(
    "Get-Value", "Get-NativeArchitecture", "Get-RiskOverridePhrase", "Set-CoDlLogContext", "Write-CoDlLog",
    "Update-ProcessPath", "Resolve-CommandPath", "Test-Detection", "Initialize-CoDlEnvironment",
    "Get-FallbackDescriptor", "Assert-DownloadIntegrity", "Invoke-CoDlAcquisition", "Invoke-PackageInstaller",
    "Invoke-NativeProcess", "Get-ArchitectureFromFileName", "Assert-OfficialUrl"
)
