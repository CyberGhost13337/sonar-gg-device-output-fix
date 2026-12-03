
param([switch]$Restore)
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$metadata = Get-Content -LiteralPath (Join-Path $root 'patch-info.json') -Raw | ConvertFrom-Json
$destination = Join-Path $env:ProgramFiles 'SteelSeries\GG\apps\sonar\SoundStage.Services.dll'
if ($metadata.Original -ne $destination) { throw 'Unexpected Sonar destination.' }
$sonarExe = Join-Path (Split-Path $destination -Parent) 'SteelSeriesSonar.exe'
Add-Type -Path (Join-Path $root 'AudioBridge.cs')
$patchPath = Join-Path $root 'SoundStage.Services.patched.dll'
if ((Get-FileHash -LiteralPath $metadata.Backup).Hash -ne $metadata.OriginalHash) { throw 'The original backup is invalid.' }
if ((Get-FileHash -LiteralPath $patchPath).Hash -ne $metadata.PatchedHash) { throw 'The staged patch is invalid.' }
$sonarVersion = [version](Get-Item -LiteralPath $sonarExe).VersionInfo.ProductVersion
if ([Reflection.AssemblyName]::GetAssemblyName($metadata.Backup).Version -ne $sonarVersion -or
    [Reflection.AssemblyName]::GetAssemblyName($patchPath).Version -ne $sonarVersion) {
    throw 'The prepared Sonar files do not match the installed Sonar executable.'
}

function Write-BinaryWithElevation([string]$source, [string]$oldHash, [string]$newHash) {
    $source64 = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($source))
    $target64 = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($destination))
    $program = @'
$ErrorActionPreference = 'Stop'
$source = [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String('SOURCE_PATH'))
$target = [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String('TARGET_PATH'))
$staged = Join-Path (Split-Path $target -Parent) ('SoundStage.Services.' + [Guid]::NewGuid().ToString('N') + '.tmp')
try {
    if ((Get-FileHash -LiteralPath $target).Hash -ne 'EXPECTED_PREVIOUS_HASH') { exit 22 }
    $bytes = [IO.File]::ReadAllBytes($source)
    $hasher = [Security.Cryptography.SHA256]::Create()
    try { $hash = [BitConverter]::ToString($hasher.ComputeHash($bytes)).Replace('-', '') } finally { $hasher.Dispose() }
    if ($hash -ne 'EXPECTED_NEW_HASH') { exit 23 }
    [IO.File]::WriteAllBytes($staged, $bytes)
    [IO.File]::SetLastWriteTimeUtc($staged,[IO.File]::GetLastWriteTimeUtc($target))
    $expectedExe = Join-Path (Split-Path $target -Parent) 'SteelSeriesSonar.exe'
    for ($attempt = 0; $attempt -lt 4; $attempt++) {
        Get-Process -Name SteelSeriesSonar -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $expectedExe } | ForEach-Object {
            Stop-Process -Id $_.Id -ErrorAction SilentlyContinue
            try { [void]$_.WaitForExit(2000) } catch [InvalidOperationException] {}
        }
        if ((Get-FileHash -LiteralPath $target).Hash -ne 'EXPECTED_PREVIOUS_HASH') { exit 22 }
        try {
            [IO.File]::Replace($staged, $target, [NullString]::Value)
            exit 0
        } catch [IO.IOException] {
            if ($attempt -eq 3) { exit 24 }
            Start-Sleep -Milliseconds 250
        }
    }
} catch {
    exit 25
} finally {
    [IO.File]::Delete($staged)
}
'@
    $program = $program.Replace('SOURCE_PATH',$source64).Replace('TARGET_PATH',$target64).Replace('EXPECTED_PREVIOUS_HASH',$oldHash).Replace('EXPECTED_NEW_HASH',$newHash)
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($program))
    $powershell = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $process = Start-Process -FilePath $powershell -Verb RunAs -WindowStyle Hidden -WorkingDirectory $env:WINDIR -ArgumentList '-NoLogo','-NoProfile','-NonInteractive','-EncodedCommand',$encoded -Wait -PassThru
    if ($process.ExitCode -ne 0) { throw "The Sonar file replacement failed with status $($process.ExitCode)." }
}

function Start-SonarAndCheck {
    $existing = @(Get-Process -Name SteelSeriesSonar -ErrorAction SilentlyContinue)
    if ($existing.Count -eq 0) {
        Start-Process -FilePath $sonarExe -WorkingDirectory (Split-Path $sonarExe -Parent) -WindowStyle Hidden
    }
    $deadline = [DateTime]::UtcNow.AddSeconds(22)
    do {
        try {
            $address = [SonarOutputSettings.SonarApi]::Discover()
            $status = Invoke-RestMethod -Uri "$address/v1/status" -TimeoutSec 2
            if ($status.isEnabled -and $status.devices) { return $status }
        } catch {}
        Start-Sleep -Milliseconds 400
    } while ([DateTime]::UtcNow -lt $deadline)
    throw 'Sonar did not become ready.'
}

$current = (Get-FileHash -LiteralPath $destination).Hash
$source = if ($Restore) { $metadata.Backup } else { $patchPath }
$expected = if ($Restore) { $metadata.PatchedHash } else { $metadata.OriginalHash }
$wanted = if ($Restore) { $metadata.OriginalHash } else { $metadata.PatchedHash }
if ($current -eq $wanted) { return (Start-SonarAndCheck) }
$rollbackFile = $metadata.Backup
$rollbackHash = $metadata.OriginalHash
if ($metadata.PreviousPatch -and $current -eq $metadata.PreviousPatchHash) {
    if ((Get-FileHash -LiteralPath $metadata.PreviousPatch).Hash -ne $metadata.PreviousPatchHash) { throw 'The previous patch backup is invalid.' }
    $expected = $metadata.PreviousPatchHash
    $rollbackFile = $metadata.PreviousPatch
    $rollbackHash = $metadata.PreviousPatchHash
}
if ($current -ne $expected) { throw 'This SteelSeries DLL is from a different build. A compatible patch must be prepared for it.' }

try {
    Write-BinaryWithElevation $source $expected $wanted
    $status = Start-SonarAndCheck
    if (!$Restore -and $status.mode -eq 'classic' -and !$status.areEndpointsConfigured) {
        throw 'Sonar reports that the patched endpoint configuration is incomplete.'
    }
    $status
} catch {
    $failure = $_
    if (!$Restore -and (Get-FileHash -LiteralPath $destination).Hash -eq $metadata.PatchedHash) {
        Write-Warning 'Restoring the previous Sonar DLL.'
        Write-BinaryWithElevation $rollbackFile $metadata.PatchedHash $rollbackHash
    }
    try { $null = Start-SonarAndCheck } catch { Write-Warning $_.Exception.Message }
    throw $failure
}
