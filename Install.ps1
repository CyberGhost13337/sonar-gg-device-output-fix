param(
    [Parameter(Mandatory)][string]$DnlibPath,
    [string]$SettingsDirectory = (Join-Path $env:LOCALAPPDATA 'SonarOutputSettings')
)
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSVersion.Major -lt 7 -or !$IsWindows) { throw 'Run this script using PowerShell 7 on Windows.' }

$source = Join-Path $PSScriptRoot 'src'
$settings = [IO.Path]::GetFullPath($SettingsDirectory)
$gg = Join-Path $env:ProgramFiles 'SteelSeries\GG'
$version = (Get-Item -LiteralPath (Join-Path $gg 'SteelSeriesGG.exe')).VersionInfo.ProductVersion
$builds = Get-Content -LiteralPath (Join-Path $source 'supported-builds.json') -Raw | ConvertFrom-Json -AsHashtable
$build = $builds[$version]
$sonar = Join-Path $gg 'apps\sonar\SteelSeriesSonar.exe'
if (!$build -or (Get-Item -LiteralPath $sonar).VersionInfo.ProductVersion -ne $build.sonarVersion) {
    throw "SteelSeries GG $version and its installed Sonar build are not a supported pair."
}
$dll = Join-Path (Split-Path $sonar -Parent) 'SoundStage.Services.dll'
$metadataPath = Join-Path $settings 'patch-info.json'
$currentHash = (Get-FileHash -LiteralPath $dll).Hash
$supportedHash = $build.sonarDllSha256
$metadata = if (Test-Path -LiteralPath $metadataPath) {
    Get-Content -LiteralPath $metadataPath -Raw | ConvertFrom-Json
}
$matchingMetadata = $metadata -and $metadata.OriginalHash -eq $supportedHash
$knownPatch = $matchingMetadata -and ($currentHash -eq $metadata.PatchedHash -or $currentHash -eq $metadata.PreviousPatchHash)
if (!$knownPatch -and $currentHash -ne $supportedHash) {
    throw 'The installed Sonar DLL does not match the current GG build. Repair the GG installation first.'
}

$clientInstaller = Join-Path $source 'Install-ClientPatch.ps1'
& $clientInstaller -StateDirectory $settings -Check

$null = New-Item -Path $settings -ItemType Directory -Force
$builder = Join-Path $source 'Build-Patch.ps1'
$builderHash = (Get-FileHash -LiteralPath $builder).Hash
$stage = Join-Path $settings 'SoundStage.Services.patched.dll'
$cached = $matchingMetadata -and $metadata.BuilderHash -eq $builderHash -and
    (Test-Path -LiteralPath $stage) -and (Get-FileHash -LiteralPath $stage).Hash -eq $metadata.PatchedHash
if (!$cached) {
    $backup = if ($matchingMetadata -and $metadata.Backup) {
        $metadata.Backup
    } else {
        Join-Path $settings "SoundStage.Services.original-$($build.sonarVersion).dll"
    }
    if (!(Test-Path -LiteralPath $backup) -and $currentHash -eq $supportedHash) {
        Copy-Item -LiteralPath $dll -Destination $backup
    }
    if (!(Test-Path -LiteralPath $backup) -or (Get-FileHash -LiteralPath $backup).Hash -ne $supportedHash) {
        throw 'The Sonar backup does not match the supported build.'
    }

    $candidate = Join-Path $settings ('SonarPatch-' + [Guid]::NewGuid().ToString('N') + '.dll')
    try {
        $dnlib = (Get-Item -LiteralPath $DnlibPath).FullName
        & $builder -InputDll $backup -OutputDll $candidate -SettingsDirectory $settings -DnlibPath $dnlib
        $next = [ordered]@{
            Backup = $backup
            Original = $dll
            OriginalHash = $supportedHash
            PatchedHash = (Get-FileHash -LiteralPath $candidate).Hash
            BuilderHash = $builderHash
        }
        if ($knownPatch -and $currentHash -ne $next.PatchedHash) {
            $previous = Join-Path $settings "SoundStage.Services.previous-$currentHash.dll"
            Copy-Item -LiteralPath $dll -Destination $previous -Force
            if ((Get-FileHash -LiteralPath $previous).Hash -ne $currentHash) { throw 'The installed Sonar DLL changed during preparation.' }
            $next.PreviousPatch = $previous
            $next.PreviousPatchHash = $currentHash
        }
        $pendingMetadata = "$candidate.json"
        $next | ConvertTo-Json | Set-Content -LiteralPath $pendingMetadata -Encoding utf8
        [IO.File]::Move($candidate,$stage,$true)
        [IO.File]::Move($pendingMetadata,$metadataPath,$true)
    } finally { [IO.File]::Delete($candidate); [IO.File]::Delete("$candidate.json") }
}

if (!(Test-Path -LiteralPath (Join-Path $settings 'playback-output.txt'))) {
    [IO.File]::WriteAllText((Join-Path $settings 'playback-output.txt'), 'Media')
}
if (!(Test-Path -LiteralPath (Join-Path $settings 'volume-step.txt'))) {
    [IO.File]::WriteAllText((Join-Path $settings 'volume-step.txt'), '2')
}
foreach ($name in 'AudioBridge.cs','Install-GGOutputPatch.ps1') {
    Copy-Item -LiteralPath (Join-Path $source $name) -Destination $settings -Force
}

$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$windowExe = Join-Path $settings 'SonarOutputSettings.exe'
$windowCandidate = Join-Path $settings ('SonarSettings-' + [Guid]::NewGuid().ToString('N') + '.exe')
try {
    & $compiler /nologo /target:winexe /platform:x64 /optimize+ /r:System.Windows.Forms.dll /r:System.Drawing.dll "/out:$windowCandidate" (Join-Path $source 'SonarOutputSettings.cs')
    if ($LASTEXITCODE) { throw 'The settings window did not compile.' }
    $state = & (Join-Path $settings 'Install-GGOutputPatch.ps1')
    [IO.File]::Move($windowCandidate,$windowExe,$true)
    Copy-Item -LiteralPath (Join-Path $source 'Sonar-Output-Settings.ps1') -Destination $settings -Force
} finally { [IO.File]::Delete($windowCandidate) }
& $clientInstaller -StateDirectory $settings
$entry = Join-Path ([Environment]::GetFolderPath('Programs')) 'Sonar Output Settings.lnk'
$shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut($entry)
$shortcut.TargetPath = $windowExe
$shortcut.WorkingDirectory = $settings
$shortcut.Description = 'Set the Windows playback output and Sonar volume shortcut step'
$shortcut.Save()
$state | Select-Object mode,areEndpointsConfigured
Write-Output 'Open Sonar Output Settings from Start.'
