[CmdletBinding()]
param()
$ErrorActionPreference = "Stop"
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ("co-dl-plan-tests-" + [Guid]::NewGuid().ToString("N"))
$passed = $false
New-Item -ItemType Directory -Path $testRoot -Force | Out-Null
$originalLocalAppData = $env:LOCALAPPDATA
$env:LOCALAPPDATA = Join-Path $testRoot "local-app-data"
New-Item -ItemType Directory -Path $env:LOCALAPPDATA -Force | Out-Null
$env:CO_DL_TEST_ROOT = $testRoot
$moduleCopy = Join-Path $testRoot "CoDl.Runtime.psm1"
$orchestratorCopy = Join-Path $testRoot "Invoke-CoDlPlan.ps1"
Copy-Item -LiteralPath (Join-Path $PSScriptRoot "CoDl.Runtime.psm1") -Destination $moduleCopy
Copy-Item -LiteralPath (Join-Path $PSScriptRoot "Invoke-CoDlPlan.ps1") -Destination $orchestratorCopy

$mocks = @'

function Wait-TestParallel([string]$Name) {
    if ($env:CO_DL_TEST_PARALLEL -ne "1") { return }
    $sync = Join-Path $env:CO_DL_TEST_ROOT "sync"
    New-Item -ItemType Directory -Path $sync -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $sync ($Name + ".marker")) -Value "started" -Encoding ASCII
    $expected = @("alpha-command", "beta-command", "payload-co-dl")
    $deadline = [DateTime]::UtcNow.AddSeconds(20)
    while ([DateTime]::UtcNow -lt $deadline) {
        $missing = @($expected | Where-Object { -not (Test-Path -LiteralPath (Join-Path $sync ($_ + ".marker"))) })
        if ($missing.Count -eq 0) { return }
        Start-Sleep -Milliseconds 100
    }
    throw "Parallel acquisition barrier timed out for $Name."
}

function Get-AuthenticodeSignature([string]$LiteralPath) {
    return [pscustomobject]@{ Status = "NotSigned"; SignerCertificate = $null }
}

function Initialize-CoDlEnvironment([string]$SkillDir, [string]$Architecture) {
    return [pscustomobject]@{ ready = $true; arch = $Architecture; python = "python"; skill_dir = $SkillDir; download_dir = $env:CO_DL_TEST_ROOT }
}

function Invoke-WingetDownload($Item, $Descriptor, [string]$Directory, [string]$Architecture, [string]$LogBase) {
    $id = [string]$Item.id
    Wait-TestParallel "$id-command"
    if ($id -eq "beta") { throw "Simulated command download failure." }
    return Join-Path $env:CO_DL_TEST_ROOT "packages\$id.msi"
}

function Invoke-CoDlDownload($Item, $Descriptor, $CoDlEnvironment, [string]$Directory, [string]$LogBase) {
    $id = [string]$Item.id
    Wait-TestParallel "$id-co-dl"
    if ($env:CO_DL_TEST_REQUIRE_PREREQS -eq "1" -and $id -eq "payload") {
        foreach ($requiredMarker in @("alpha.installed", "beta.installed")) {
            if (-not (Test-Path -LiteralPath (Join-Path $env:CO_DL_TEST_ROOT $requiredMarker))) { throw "Payload acquisition started before prerequisite retests." }
        }
    }
    return Join-Path $env:CO_DL_TEST_ROOT "packages\$id.msi"
}

function Invoke-PackageInstaller {
    param($Descriptor, [string]$Path, [string]$LogBase, [string[]]$Overrides = @(), [bool]$OverridesConfirmed = $false)
    $spec = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    $id = [IO.Path]::GetFileNameWithoutExtension($Path)
    if ($env:CO_DL_TEST_INSTALL_LOG) { Add-Content -LiteralPath $env:CO_DL_TEST_INSTALL_LOG -Value $id -Encoding ASCII }
    if ($spec.marker) {
        $markerParent = Split-Path -Parent ([string]$spec.marker)
        New-Item -ItemType Directory -Path $markerParent -Force | Out-Null
        Set-Content -LiteralPath ([string]$spec.marker) -Value "installed" -Encoding ASCII
    }
    return [int]$spec.exitCode
}
'@
Add-Content -LiteralPath $moduleCopy -Value $mocks -Encoding UTF8

function Assert-Test([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

function New-Package([string]$Id, [string]$Marker, [int]$ExitCode = 0) {
    $directory = Join-Path $testRoot "packages"
    New-Item -ItemType Directory -Path $directory -Force | Out-Null
    $path = Join-Path $directory "$Id.msi"
    $spec = [ordered]@{ exitCode = $ExitCode; marker = $Marker } | ConvertTo-Json -Compress
    $spec | Out-File -LiteralPath $path -Encoding UTF8
    $file = Get-Item -LiteralPath $path
    return [pscustomobject]@{ Path = $path; Size = $file.Length; Hash = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash }
}

function New-TestItem {
    param(
        [string]$Id,
        $Package,
        [string]$DetectPath,
        [string[]]$Overrides = @(),
        [bool]$Required = $true,
        [string[]]$DependsOn = @(),
        [switch]$WithCommand,
        [switch]$BadHash,
        [switch]$Blacklisted
    )
    $hostName = "vendor.test"
    if ($Blacklisted) { $hostName = "pc6.com" }
    $hash = $Package.Hash
    if ($BadHash) { $hash = "0" * 64 }
    $item = [ordered]@{
        id = $Id
        version = "1.2.3"
        purpose = "Simulated purpose for $Id"
        required = $Required
        dependsOn = $DependsOn
        fallback = [ordered]@{
            kind = "direct"
            officialPage = "https://$hostName/$Id"
            officialHosts = @($hostName)
            installer = "msi"
            silentArgs = ""
            assets = [ordered]@{
                x64 = [ordered]@{
                    url = "https://$hostName/$Id.msi"
                    fileName = "$Id.msi"
                    size = $Package.Size
                    sha256 = $hash
                }
            }
        }
        overrides = $Overrides
    }
    if ($DetectPath) { $item["detect"] = [ordered]@{ type = "file"; path = $DetectPath } }
    if ($WithCommand) { $item["command"] = [ordered]@{ type = "winget"; id = "Vendor.$Id"; version = "1.2.3" } }
    return $item
}

function Write-TestPlan {
    param(
        [string]$Name,
        [array]$Prerequisites,
        $Payload,
        [bool]$AutoInstall,
        [switch]$ConfirmedOverrides
    )
    $plan = [ordered]@{
        schemaVersion = 1
        id = $Name
        downloadDir = Join-Path $testRoot "downloads"
        autoInstall = $AutoInstall
        prerequisites = $Prerequisites
        payload = $Payload
    }
    if ($ConfirmedOverrides) { $plan["riskOverrideConfirmation"] = -join [char[]]@(0x4ECD, 0x8981, 0x6267, 0x884C) }
    $path = Join-Path $testRoot "$Name.json"
    $plan | ConvertTo-Json -Depth 12 | Out-File -LiteralPath $path -Encoding UTF8
    return $path
}

function Invoke-TestPlan([string]$Path, [bool]$Execute = $true, [switch]$AllowOptionalFailure) {
    $arguments = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $orchestratorCopy, "-PlanPath", $Path, "-Architecture", "x64")
    if ($Execute) { $arguments += "-Execute" }
    if ($AllowOptionalFailure) { $arguments += "-AllowOptionalFailure" }
    $previousPreference = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try { $output = & powershell @arguments 2>&1 } finally { $ErrorActionPreference = $previousPreference }
    $exitCode = $LASTEXITCODE
    $jsonLine = $output | Where-Object { ([string]$_) -match '^\s*\{' } | Select-Object -Last 1
    if (-not $jsonLine) { throw "No JSON result. Output: $($output -join "`n")" }
    return [pscustomobject]@{ State = ($jsonLine | ConvertFrom-Json); ExitCode = $exitCode; Output = $output }
}

try {
    $alpha = New-Package "alpha" (Join-Path $testRoot "alpha.installed")
    $beta = New-Package "beta" (Join-Path $testRoot "beta.installed")
    $payload = New-Package "payload" (Join-Path $testRoot "payload.installed")

    $whatIfAlpha = New-TestItem "alpha" $alpha (Join-Path $testRoot "whatif-alpha.installed") -WithCommand
    $whatIfPayload = New-TestItem "payload" $payload ""
    $whatIfPlan = Write-TestPlan "whatif-plan" @($whatIfAlpha) $whatIfPayload $true
    $whatIfDownload = Join-Path $testRoot "downloads\whatif-plan"
    $run = Invoke-TestPlan $whatIfPlan $false
    Assert-Test ($run.State.status -eq "what_if" -and $run.ExitCode -eq 0) "WhatIf did not complete successfully."
    Assert-Test (-not (Test-Path -LiteralPath $whatIfDownload)) "WhatIf created a download directory."
    Write-Output "PASS WhatIf performs detection without downloads or state changes."

    $downloadAlpha = New-TestItem "alpha" $alpha (Join-Path $testRoot "download-alpha.installed") -WithCommand
    $downloadBeta = New-TestItem "beta" $beta (Join-Path $testRoot "download-beta.installed") -WithCommand
    $downloadPayload = New-TestItem "payload" $payload ""
    $downloadPlan = Write-TestPlan "download-plan" @($downloadAlpha, $downloadBeta) $downloadPayload $false
    $env:CO_DL_TEST_PARALLEL = "1"
    $run = Invoke-TestPlan $downloadPlan
    $env:CO_DL_TEST_PARALLEL = $null
    Assert-Test ($run.State.status -eq "succeeded") "Download-only plan failed: $($run.Output -join "`n")"
    Assert-Test ($run.State.prerequisites[0].source -eq "command" -and $run.State.prerequisites[1].source -eq "co-dl") "Independent command fallback was not preserved."
    Assert-Test ($run.State.payload.status -eq "downloaded") "Payload was not downloaded."
    Write-Output "PASS Missing items download in parallel and fall back independently."

    $autoAlpha = New-TestItem "alpha" $alpha (Join-Path $testRoot "alpha.installed") -Overrides @("unsigned") -WithCommand
    $autoBeta = New-TestItem "beta" $beta (Join-Path $testRoot "beta.installed") -Overrides @("unsigned") -DependsOn @("alpha") -WithCommand
    $autoPayload = New-TestItem "payload" $payload "" -Overrides @("unsigned")
    $autoPlan = Write-TestPlan "auto-plan" @($autoBeta, $autoAlpha) $autoPayload $true -ConfirmedOverrides
    $env:CO_DL_TEST_REQUIRE_PREREQS = "1"
    $env:CO_DL_TEST_INSTALL_LOG = Join-Path $testRoot "install-order.log"
    $run = Invoke-TestPlan $autoPlan
    $env:CO_DL_TEST_REQUIRE_PREREQS = $null
    Assert-Test ($run.State.status -eq "succeeded") "Auto-install simulation failed: $($run.Output -join "`n")"
    $order = @(Get-Content -LiteralPath $env:CO_DL_TEST_INSTALL_LOG)
    Assert-Test (($order -join ",") -eq "alpha,beta,payload") "Install order was not dependency ordered and sequential: $($order -join ',')"
    Assert-Test ($run.State.prerequisites[0].retest -eq "passed" -and $run.State.prerequisites[1].retest -eq "passed") "Prerequisite retests did not pass."
    Assert-Test ($run.State.payload.retest -eq "not_declared") "Payload without detection was not reported accurately."
    $env:CO_DL_TEST_INSTALL_LOG = $null
    Write-Output "PASS Prerequisites install sequentially after parallel acquisition and retest before payload acquisition."

    $badRetest = New-Package "bad-retest" $null
    $badItem = New-TestItem "bad-retest" $badRetest (Join-Path $testRoot "bad-retest.installed") -Overrides @("unsigned")
    $blockedPayload = New-TestItem "payload" $payload "" -Overrides @("unsigned")
    $blockedPlan = Write-TestPlan "blocked-plan" @($badItem) $blockedPayload $true -ConfirmedOverrides
    $run = Invoke-TestPlan $blockedPlan
    Assert-Test ($run.State.status -eq "needs_manual" -and $run.State.payload.status -eq "not_run_prerequisite_failed") "Failed required retest did not block payload."
    Write-Output "PASS A required installer exit 0 followed by failed retest blocks the payload."

    $mismatchItem = New-TestItem "alpha" $alpha (Join-Path $testRoot "mismatch.installed") -Overrides @("unsigned") -BadHash
    $mismatchPayload = New-TestItem "payload" $payload "" -Overrides @("unsigned")
    $mismatchPlan = Write-TestPlan "mismatch-plan" @($mismatchItem) $mismatchPayload $true -ConfirmedOverrides
    $run = Invoke-TestPlan $mismatchPlan
    Assert-Test ($run.State.status -eq "hard_stop" -and $run.ExitCode -eq 2) "SHA-256 mismatch was not a hard stop."
    Write-Output "PASS SHA-256 mismatch is a non-overridable hard stop."

    $optionalItem = New-TestItem "bad-retest" $badRetest (Join-Path $testRoot "optional-bad.installed") -Overrides @("unsigned") -Required $false
    $optionalPayload = New-TestItem "payload" $payload "" -Overrides @("unsigned")
    $optionalPlan = Write-TestPlan "optional-plan" @($optionalItem) $optionalPayload $true -ConfirmedOverrides
    $run = Invoke-TestPlan $optionalPlan
    Assert-Test ($run.State.status -eq "optional_prerequisites_failed" -and $run.ExitCode -eq 10) "Optional failure did not request user confirmation."
    $run = Invoke-TestPlan $optionalPlan $true -AllowOptionalFailure
    Assert-Test ($run.State.status -eq "completed_with_warnings" -and $run.State.payload.status -eq "installed") "Confirmed optional failure did not continue with warnings."
    Write-Output "PASS Optional prerequisite failure pauses for confirmation and can continue explicitly."

    $riskPackage = New-Package "risk" (Join-Path $testRoot "risk.installed")
    $riskItem = New-TestItem "risk" $riskPackage ""
    $riskItem.fallback.assets.x64.Remove("sha256")
    $riskPlan = Write-TestPlan "risk-plan" @() $riskItem $true
    $run = Invoke-TestPlan $riskPlan
    Assert-Test ($run.State.status -eq "needs_override" -and $run.ExitCode -eq 3) "Missing hash and signature did not require overrides."
    $riskConfirmedItem = New-TestItem "risk" $riskPackage "" -Overrides @("no_hash", "unsigned")
    $riskConfirmedItem.fallback.assets.x64.Remove("sha256")
    $riskConfirmedPlan = Write-TestPlan "risk-confirmed-plan" @() $riskConfirmedItem $true -ConfirmedOverrides
    $run = Invoke-TestPlan $riskConfirmedPlan
    Assert-Test ($run.State.status -eq "succeeded" -and $run.State.payload.appliedOverrides.Count -eq 2) "Recorded second confirmation did not apply the exact risk overrides."
    Write-Output "PASS Risk overrides require and record explicit second confirmation."

    $blacklistedItem = New-TestItem "payload" $payload "" -Blacklisted
    $blacklistedPlan = Write-TestPlan "blacklisted-plan" @() $blacklistedItem $false
    $run = Invoke-TestPlan $blacklistedPlan
    Assert-Test ($run.State.status -eq "hard_stop" -and $run.ExitCode -eq 2) "Blacklisted source was not stopped."
    Write-Output "PASS Blacklisted sources are hard-stopped before installation."

    $traversalItem = New-TestItem "payload" $payload ""
    $traversalItem.fallback.assets.x64.fileName = "..\payload.msi"
    $traversalPlan = Write-TestPlan "traversal-plan" @() $traversalItem $false
    $run = Invoke-TestPlan $traversalPlan
    Assert-Test ($run.State.status -eq "hard_stop" -and $run.ExitCode -eq 2) "Path traversal in fileName was not stopped."
    Write-Output "PASS Asset file names cannot escape the confirmed download directory."

    $invalidObject = Get-Content -LiteralPath $blacklistedPlan -Raw -Encoding UTF8 | ConvertFrom-Json
    $invalidObject.id = "invalid-boolean-plan"
    $invalidObject.payload.fallback.officialPage = "https://vendor.test/payload"
    $invalidObject.payload.fallback.officialHosts = @("vendor.test")
    $invalidObject.payload.fallback.assets.x64.url = "https://vendor.test/payload.msi"
    $invalidObject.autoInstall = "false"
    $invalidBooleanPlan = Join-Path $testRoot "invalid-boolean-plan.json"
    $invalidObject | ConvertTo-Json -Depth 12 | Out-File -LiteralPath $invalidBooleanPlan -Encoding UTF8
    $run = Invoke-TestPlan $invalidBooleanPlan $false
    Assert-Test ($run.State.status -eq "invalid_plan" -and $run.ExitCode -eq 2) "String autoInstall was accepted as a boolean."
    Write-Output "PASS Plan mode requires an actual JSON boolean."

    $passed = $true
    Write-Output "ALL SIMULATED ORCHESTRATION TESTS PASSED"
} finally {
    $env:LOCALAPPDATA = $originalLocalAppData
    $env:CO_DL_TEST_ROOT = $null
    $env:CO_DL_TEST_PARALLEL = $null
    $env:CO_DL_TEST_REQUIRE_PREREQS = $null
    $env:CO_DL_TEST_INSTALL_LOG = $null
    if ($passed) { Remove-Item -LiteralPath $testRoot -Recurse -Force -ErrorAction SilentlyContinue }
    else { Write-Output "Test artifacts retained at $testRoot" }
}
