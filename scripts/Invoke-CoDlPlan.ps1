[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter(Mandatory = $true)][string]$PlanPath,
    [switch]$Execute,
    [switch]$AllowOptionalFailure,
    [ValidateSet("x64", "arm64", "x86")][string]$Architecture
)

$ErrorActionPreference = "Stop"
$modulePath = Join-Path $PSScriptRoot "CoDl.Runtime.psm1"
Import-Module $modulePath -Force
if ([string]::IsNullOrWhiteSpace($Architecture)) { $Architecture = Get-NativeArchitecture }
$script:PlanOnly = (-not $Execute) -or [bool]$WhatIfPreference

function Exit-Validation([string]$Message) {
    $result = [ordered]@{ schemaVersion = 1; status = "invalid_plan"; error = $Message }
    Write-Output ($result | ConvertTo-Json -Depth 6 -Compress)
    exit 2
}

function Assert-Plan($Plan) {
    if ($null -eq $Plan -or (Get-Value $Plan "schemaVersion") -ne 1) { throw "schemaVersion must be 1." }
    $planId = [string](Get-Value $Plan "id")
    if ($planId -notmatch "^[a-z0-9]+(?:-[a-z0-9]+)*$") { throw "Plan id must be lowercase kebab-case." }
    $downloadDir = [string](Get-Value $Plan "downloadDir")
    if (-not [IO.Path]::IsPathRooted($downloadDir)) { throw "downloadDir must be an absolute path." }
    $autoInstallValue = Get-Value $Plan "autoInstall"
    if ($null -eq $autoInstallValue -or $autoInstallValue -isnot [bool]) { throw "autoInstall must explicitly be a JSON boolean." }
    if ($null -eq (Get-Value $Plan "payload")) { throw "A project payload is required." }
    $items = @((Get-Value $Plan "prerequisites")) + @((Get-Value $Plan "payload"))
    $ids = @{}
    $allOverrides = @()
    foreach ($item in $items) {
        if ($null -eq $item) { continue }
        $id = [string](Get-Value $item "id")
        if ($id -notmatch "^[a-z0-9]+(?:-[a-z0-9]+)*$") { throw "Item ids must be lowercase kebab-case: $id" }
        if ($ids.ContainsKey($id)) { throw "Duplicate item id: $id" }
        $ids[$id] = $true
        if ([string]::IsNullOrWhiteSpace([string](Get-Value $item "version")) -or (Get-Value $item "version") -eq "latest") { throw "Item $id must pin an exact stable version." }
        if ([string]::IsNullOrWhiteSpace([string](Get-Value $item "purpose"))) { throw "Item $id must declare its purpose." }
        $fallback = Get-Value $item "fallback"
        if ($null -eq $fallback) { throw "Item $id requires an official fallback." }
        if ((Get-Value $fallback "kind") -notin @("direct", "github")) { throw "Item $id has an unsupported fallback kind." }
        if ((Get-Value $fallback "kind") -eq "github" -and ([string]::IsNullOrWhiteSpace([string](Get-Value $fallback "repo")) -or [string]::IsNullOrWhiteSpace([string](Get-Value $fallback "tag")))) {
            throw "Item $id must pin an official GitHub repo and release tag."
        }
        if ((Get-Value $fallback "kind") -eq "github" -and [string](Get-Value $fallback "repo") -notmatch "^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$") {
            throw "Item $id has an invalid GitHub repository format."
        }
        if ((Get-Value $fallback "kind") -eq "direct" -and ($null -eq (Get-Value $fallback "assets") -or $null -eq (Get-Value $fallback "officialHosts"))) {
            throw "Item $id must declare direct assets and officialHosts."
        }
        if ((Get-Value $fallback "installer") -notin @("exe", "msi", "none")) { throw "Item $id has an unsupported installer kind." }
        if ((Get-Value $Plan "autoInstall") -and -not [string]::IsNullOrWhiteSpace([string](Get-Value $fallback "silentArgs")) -and [string]::IsNullOrWhiteSpace([string](Get-Value $fallback "silentArgsSource"))) {
            throw "Item $id must cite the official documentation for silentArgs."
        }
        $overrides = @((Get-Value $item "overrides") | ForEach-Object { [string]$_ })
        foreach ($override in $overrides) {
            if ($override -notin @("no_hash", "unsigned", "unknown_signer", "interactive_install")) { throw "Item $id has an unknown risk override: $override" }
        }
        $allOverrides += $overrides
        $detect = Get-Value $item "detect"
        if ($item -ne (Get-Value $Plan "payload") -and $null -eq $detect) { throw "Prerequisite $id requires a detection declaration." }
        if ($null -ne $detect -and (Get-Value $detect "type") -notin @("command", "registry", "file")) { throw "Item $id has an unsupported detection type." }
    }
    if ($allOverrides.Count -gt 0 -and [string](Get-Value $Plan "riskOverrideConfirmation") -cne (Get-RiskOverridePhrase)) {
        throw "Risk overrides require the exact second-confirmation phrase."
    }
    $prerequisites = @((Get-Value $Plan "prerequisites") | Where-Object { $null -ne $_ })
    foreach ($item in $prerequisites) {
        foreach ($dependency in @((Get-Value $item "dependsOn"))) {
            if ($null -ne $dependency -and -not $ids.ContainsKey([string]$dependency)) { throw "Unknown dependency $dependency for $($item.id)." }
        }
    }
    $remaining = New-Object Collections.ArrayList
    [void]$remaining.AddRange($prerequisites)
    $ordered = @()
    $placed = @{}
    while ($remaining.Count -gt 0) {
        $progress = $false
        for ($index = 0; $index -lt $remaining.Count;) {
            $item = $remaining[$index]
            $dependencies = @((Get-Value $item "dependsOn") | Where-Object { $null -ne $_ } | ForEach-Object { [string]$_ })
            $ready = $true
            foreach ($dependency in $dependencies) { if (-not $placed.ContainsKey($dependency)) { $ready = $false; break } }
            if ($ready) {
                $ordered += $item
                $placed[[string]$item.id] = $true
                $remaining.RemoveAt($index)
                $progress = $true
            } else { $index++ }
        }
        if (-not $progress) { throw "Prerequisite dependencies contain a cycle." }
    }
    return $ordered
}

function Set-Property($InputObject, [string]$Name, $Value) {
    $InputObject | Add-Member -NotePropertyName $Name -NotePropertyValue $Value -Force
}

function New-BaseResult($Item, [string]$Status) {
    return [pscustomobject]@{
        id = [string](Get-Value $Item "id")
        version = [string](Get-Value $Item "version")
        purpose = [string](Get-Value $Item "purpose")
        required = (-not ((Get-Value $Item "required") -eq $false))
        status = $Status
        path = $null
        source = $null
        sha256 = $null
        signature = $null
        officialPage = [string](Get-Value (Get-Value $Item "fallback") "officialPage")
    }
}

function New-AcquisitionResult($Item, $Record, [bool]$AutoInstall) {
    $result = New-BaseResult $Item "failed"
    if ($null -eq $Record -or -not $Record.ok) {
        if ($null -ne $Record -and $Record.hardStop) { $result.status = "hard_stop" }
        if ($null -ne $Record) { Set-Property $result "error" ([string]$Record.error) }
        else { Set-Property $result "error" "The acquisition job returned no result." }
        return $result
    }
    $acquisition = $Record.result
    $result.path = [string]$acquisition.Path
    $result.source = [string]$acquisition.Source
    $result.sha256 = [string]$acquisition.ActualHash
    $result.signature = [string]$acquisition.SignatureStatus
    Set-Property $result "signerSubject" ([string]$acquisition.SignerSubject)
    Set-Property $result "neededOverrides" @($acquisition.NeededOverrides)
    Set-Property $result "appliedOverrides" @($acquisition.AppliedOverrides)
    if ($acquisition.CommandError) { Set-Property $result "commandError" ([string]$acquisition.CommandError) }
    if ($AutoInstall -and @($acquisition.MissingOverrides).Count -gt 0) {
        $result.status = "needs_override"
        Set-Property $result "missingOverrides" @($acquisition.MissingOverrides)
    } else { $result.status = "downloaded" }
    return $result
}

function Start-Acquisitions {
    param(
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][array]$Items,
        [Parameter(Mandatory = $true)]$CoDlEnvironment,
        [Parameter(Mandatory = $true)][string]$DownloadRoot,
        [Parameter(Mandatory = $true)][string]$LogDirectory,
        [bool]$AutoInstall,
        [bool]$OverridesConfirmed
    )
    $jobs = @()
    foreach ($item in $Items) {
        $overrides = @((Get-Value $item "overrides") | ForEach-Object { [string]$_ })
        $overrideText = $overrides -join ","
        $jobs += Start-Job -Name "co-dl-$($item.id)" -ScriptBlock {
            param($ModulePath, $Item, $Environment, $TargetArchitecture, $Root, $Logs, $Install, $ItemOverrideText, $Confirmed)
            $ErrorActionPreference = "Stop"
            try {
                Import-Module $ModulePath -Force
                $itemOverrides = @($ItemOverrideText -split "," | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
                $jobLog = Join-Path $Logs (([string]$Item.id) + "-job.log")
                Set-CoDlLogContext $jobLog
                $acquisition = Invoke-CoDlAcquisition -Item $Item -CoDlEnvironment $Environment -Architecture $TargetArchitecture -DownloadRoot $Root -LogDirectory $Logs -AutoInstall ([bool]$Install) -Overrides $itemOverrides -OverridesConfirmed ([bool]$Confirmed)
                [pscustomobject]@{ id = [string]$Item.id; ok = $true; result = $acquisition; log = $jobLog }
            } catch {
                $message = $_.Exception.Message
                [pscustomobject]@{ id = [string]$Item.id; ok = $false; hardStop = $message.StartsWith("HARD_STOP:"); error = $message; officialPage = [string]$Item.fallback.officialPage }
            }
        } -ArgumentList $modulePath, $item, $CoDlEnvironment, $Architecture, $DownloadRoot, $LogDirectory, ([int]$AutoInstall), $overrideText, ([int]$OverridesConfirmed)
    }
    if ($jobs.Count -gt 0) { Wait-Job -Job $jobs | Out-Null }
    $records = @{}
    foreach ($job in $jobs) {
        $output = @(Receive-Job -Job $job -ErrorAction SilentlyContinue)
        $record = $output | Where-Object { $null -ne $_.PSObject.Properties["id"] } | Select-Object -Last 1
        if ($null -eq $record) {
            $itemId = $job.Name.Substring(6)
            $record = [pscustomobject]@{ id = $itemId; ok = $false; hardStop = $false; error = "Acquisition job ended without a result. Job state: $($job.State)" }
        }
        $records[[string]$record.id] = $record
        Remove-Job -Job $job -Force
    }
    return $records
}

function Complete-Run([string]$Status, [int]$ExitCode) {
    $script:State["status"] = $Status
    $script:State["endedAt"] = [DateTime]::UtcNow.ToString("o")
    $script:State["prerequisites"] = @($script:OrderedPrerequisites | ForEach-Object { $script:ResultMap[[string]$_.id] })
    $json = $script:State | ConvertTo-Json -Depth 12
    if (-not $script:PlanOnly) { $json | Out-File -LiteralPath $script:StateFile -Encoding UTF8 }
    Write-Output ($script:State | ConvertTo-Json -Depth 12 -Compress)
    exit $ExitCode
}

function Stop-ForRequiredItem($ItemResult, [string]$PayloadStatus) {
    $script:State["payload"] = [ordered]@{ status = $PayloadStatus; blockedBy = [string]$ItemResult.id }
    if ($ItemResult.status -eq "hard_stop") { Complete-Run "hard_stop" 2 }
    if ($ItemResult.status -eq "needs_override") { Complete-Run "needs_override" 3 }
    Complete-Run "needs_manual" 1
}

try {
    if (-not (Test-Path -LiteralPath $PlanPath -PathType Leaf)) { Exit-Validation "Plan file not found: $PlanPath" }
    try { $plan = Get-Content -LiteralPath $PlanPath -Raw -Encoding UTF8 | ConvertFrom-Json } catch { Exit-Validation $_.Exception.Message }
    try { $script:OrderedPrerequisites = @(Assert-Plan $plan) } catch { Exit-Validation $_.Exception.Message }
    $autoInstall = [bool](Get-Value $plan "autoInstall")
    $overridesConfirmed = [string](Get-Value $plan "riskOverrideConfirmation") -ceq (Get-RiskOverridePhrase)
    $planId = [string]$plan.id
    $mode = "download_only"
    if ($autoInstall) { $mode = "auto_install" }
    if ($script:PlanOnly) { $mode = "what_if" }
    $runRoot = Join-Path $env:LOCALAPPDATA "co-dl\runs\$planId"
    $logDirectory = Join-Path $runRoot "logs"
    $script:LogFile = Join-Path $logDirectory "coordinator.log"
    $script:StateFile = Join-Path $runRoot "status.json"
    $downloadRoot = Join-Path ([string]$plan.downloadDir) $planId
    if (-not $script:PlanOnly) {
        New-Item -ItemType Directory -Path $logDirectory -Force | Out-Null
        New-Item -ItemType Directory -Path $downloadRoot -Force | Out-Null
        Copy-Item -LiteralPath $PlanPath -Destination (Join-Path $runRoot "plan.executed.json") -Force
    }
    if (-not $script:PlanOnly) { Set-CoDlLogContext $script:LogFile }
    $script:ResultMap = @{}
    $script:AcquisitionMap = @{}
    $script:State = [ordered]@{
        schemaVersion = 1
        id = $planId
        mode = $mode
        architecture = $Architecture
        status = "running"
        startedAt = [DateTime]::UtcNow.ToString("o")
        endedAt = $null
        downloadDirectory = $downloadRoot
        log = $(if ($script:PlanOnly) { $null } else { $script:LogFile })
        optionalFailuresAccepted = [bool]$AllowOptionalFailure
        prerequisites = @()
        payload = [ordered]@{ id = [string]$plan.payload.id; status = "pending" }
    }
    if (-not $script:PlanOnly) { $script:State | ConvertTo-Json -Depth 12 | Out-File -LiteralPath $script:StateFile -Encoding UTF8 }
    Write-CoDlLog "Starting co-dl plan $planId in $mode mode."

    $pendingPrerequisites = @()
    foreach ($item in $script:OrderedPrerequisites) {
        $satisfied = Test-Detection $item.detect
        if ($satisfied) {
            $script:ResultMap[[string]$item.id] = New-BaseResult $item "satisfied"
        } elseif ($script:PlanOnly) {
            $script:ResultMap[[string]$item.id] = New-BaseResult $item "what_if"
        } else { $pendingPrerequisites += $item }
    }
    if ($script:PlanOnly) {
        $payloadResult = New-BaseResult $plan.payload "what_if"
        $script:State["payload"] = $payloadResult
        Complete-Run "what_if" 0
    }

    $coDlEnvironment = Initialize-CoDlEnvironment -SkillDir (Split-Path -Parent $PSScriptRoot) -Architecture $Architecture

    if (-not $autoInstall) {
        $items = @($pendingPrerequisites) + @($plan.payload)
        $records = Start-Acquisitions -Items $items -CoDlEnvironment $coDlEnvironment -DownloadRoot $downloadRoot -LogDirectory $logDirectory -AutoInstall $false -OverridesConfirmed $overridesConfirmed
        $optionalFailure = $false
        $requiredFailure = $null
        foreach ($item in $items) {
            $record = $records[[string]$item.id]
            $result = New-AcquisitionResult $item $record $false
            if ($item.id -eq $plan.payload.id) { $script:State["payload"] = $result; continue }
            $script:ResultMap[[string]$item.id] = $result
            if ($result.status -in @("failed", "hard_stop")) {
                if ($result.required) { if ($null -eq $requiredFailure) { $requiredFailure = $result } } else { $optionalFailure = $true }
            }
        }
        if ($null -ne $requiredFailure) { if ($requiredFailure.status -eq "hard_stop") { Complete-Run "hard_stop" 2 } else { Complete-Run "needs_manual" 1 } }
        if (($script:State["payload"].status) -eq "hard_stop") { Complete-Run "hard_stop" 2 }
        if (($script:State["payload"].status) -eq "failed") { Complete-Run "needs_manual" 1 }
        if ($optionalFailure) { Complete-Run "completed_with_warnings" 0 }
        Complete-Run "succeeded" 0
    }

    $records = Start-Acquisitions -Items $pendingPrerequisites -CoDlEnvironment $coDlEnvironment -DownloadRoot $downloadRoot -LogDirectory $logDirectory -AutoInstall $true -OverridesConfirmed $overridesConfirmed
    foreach ($item in $pendingPrerequisites) {
        $record = $records[[string]$item.id]
        $script:AcquisitionMap[[string]$item.id] = $record
        $script:ResultMap[[string]$item.id] = New-AcquisitionResult $item $record $true
    }

    $optionalFailure = $false
    $payloadStarted = $false
    foreach ($item in $script:OrderedPrerequisites) {
        $id = [string]$item.id
        $result = $script:ResultMap[$id]
        if ($result.status -eq "satisfied") { continue }
        if ($result.status -in @("failed", "hard_stop", "needs_override")) {
            if ($result.required) { Stop-ForRequiredItem $result "not_run_prerequisite_failed" }
            $optionalFailure = $true
            continue
        }
        Write-CoDlLog "Installing prerequisite $id after its acquisition and validation."
        try {
            $record = $script:AcquisitionMap[$id]
            $acquisition = $record.result
            $overrides = @((Get-Value $item "overrides") | ForEach-Object { [string]$_ })
            $code = Invoke-PackageInstaller -Descriptor $acquisition.Descriptor -Path ([string]$acquisition.Path) -LogBase (Join-Path $logDirectory "$id-install") -Overrides $overrides -OverridesConfirmed $overridesConfirmed
            Set-Property $result "exitCode" $code
            if ($code -eq 3010) {
                $result.status = "reboot_required"
                $script:State["payload"] = [ordered]@{ status = "not_run_reboot_required"; blockedBy = $id }
                Complete-Run "reboot_required" 3010
            }
            if ($code -eq 1223) {
                $result.status = "cancelled"
                $script:State["payload"] = [ordered]@{ status = "not_run_cancelled"; blockedBy = $id }
                Complete-Run "cancelled" 1223
            }
            if ($code -ne 0) { throw "Installer exit code $code. Review the installer log before retrying." }
            Start-Sleep -Seconds 2
            if (-not (Test-Detection $item.detect)) { throw "Installer returned success but the same detection still fails after PATH refresh." }
            $result.status = "installed"
            Set-Property $result "retest" "passed"
        } catch {
            if ($_.Exception.Message.StartsWith("HARD_STOP:")) { $result.status = "hard_stop" } else { $result.status = "failed" }
            Set-Property $result "error" $_.Exception.Message
            Set-Property $result "retest" "failed"
            if ($result.required) { Stop-ForRequiredItem $result "not_run_prerequisite_failed" }
            $optionalFailure = $true
        }
    }

    if ($optionalFailure -and -not $AllowOptionalFailure) {
        $script:State["payload"] = [ordered]@{ status = "pending_user_confirmation"; reason = "optional_prerequisites_failed" }
        Complete-Run "optional_prerequisites_failed" 10
    }

    $payloadRecords = Start-Acquisitions -Items @($plan.payload) -CoDlEnvironment $coDlEnvironment -DownloadRoot $downloadRoot -LogDirectory $logDirectory -AutoInstall $true -OverridesConfirmed $overridesConfirmed
    $payloadRecord = $payloadRecords[[string]$plan.payload.id]
    $payloadResult = New-AcquisitionResult $plan.payload $payloadRecord $true
    $script:State["payload"] = $payloadResult
    if ($payloadResult.status -eq "hard_stop") { Complete-Run "hard_stop" 2 }
    if ($payloadResult.status -eq "needs_override") { Complete-Run "needs_override" 3 }
    if ($payloadResult.status -eq "failed") { Complete-Run "needs_manual" 1 }

    if ($payloadRecord.result.Descriptor.Installer -eq "none") {
        Set-Property $payloadResult "installation" "not_applicable"
        Set-Property $payloadResult "retest" "not_applicable"
        if ($optionalFailure) { Complete-Run "completed_with_warnings" 0 }
        Complete-Run "succeeded" 0
    }

    $payloadStarted = $true
    try {
        $payloadOverrides = @((Get-Value $plan.payload "overrides") | ForEach-Object { [string]$_ })
        $payloadCode = Invoke-PackageInstaller -Descriptor $payloadRecord.result.Descriptor -Path ([string]$payloadRecord.result.Path) -LogBase (Join-Path $logDirectory "payload-install") -Overrides $payloadOverrides -OverridesConfirmed $overridesConfirmed
        Set-Property $payloadResult "exitCode" $payloadCode
        if ($payloadCode -eq 3010) { $payloadResult.status = "reboot_required"; Complete-Run "reboot_required" 3010 }
        if ($payloadCode -eq 1223) { $payloadResult.status = "cancelled"; Complete-Run "cancelled" 1223 }
        if ($payloadCode -ne 0) { throw "Payload installer exit code $payloadCode. Review the installer log before retrying." }
        if ($null -ne (Get-Value $plan.payload "detect")) {
            Start-Sleep -Seconds 2
            if (-not (Test-Detection $plan.payload.detect)) { throw "Payload installer returned success but the declared detection still fails after PATH refresh." }
            Set-Property $payloadResult "retest" "passed"
        } else {
            Set-Property $payloadResult "retest" "not_declared"
            Set-Property $payloadResult "retestMessage" "No post-install detection was declared; independent retest was not performed."
        }
        $payloadResult.status = "installed"
    } catch {
        $payloadResult.status = $(if ($_.Exception.Message.StartsWith("HARD_STOP:")) { "hard_stop" } else { "failed" })
        Set-Property $payloadResult "error" $_.Exception.Message
        Set-Property $payloadResult "retest" "failed"
        if ($payloadResult.status -eq "hard_stop") { Complete-Run "hard_stop" 2 }
        Complete-Run "failed" 1
    }
    if ($optionalFailure) { Complete-Run "completed_with_warnings" 0 }
    Complete-Run "succeeded" 0
} catch {
    Write-CoDlLog "Unhandled coordinator failure: $($_.Exception.Message)"
    if ($null -ne $script:State) {
        $script:State["payload"] = [ordered]@{ status = $(if ($payloadStarted) { "failed" } else { "not_run_error" }); error = $_.Exception.Message }
        Complete-Run "failed" 1
    }
    Exit-Validation $_.Exception.Message
}
