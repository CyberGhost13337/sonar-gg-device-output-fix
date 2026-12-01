param([Parameter(Mandatory)][string]$DnlibPath)
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSVersion.Major -lt 7 -or !$IsWindows) { throw 'Run this script using PowerShell 7 on Windows.' }

$source = Join-Path $PSScriptRoot 'src'
$settings = Join-Path $env:LOCALAPPDATA 'SonarOutputSettings'
$dll = Join-Path $env:ProgramFiles 'SteelSeries\GG\apps\sonar\SoundStage.Services.dll'
$metadataPath = Join-Path $settings 'patch-info.json'
$currentHash = (Get-FileHash -LiteralPath $dll).Hash
$supportedHash = (Get-Content -LiteralPath (Join-Path $source 'supported-sha256.txt') -Raw).Trim()
$metadata = if (Test-Path -LiteralPath $metadataPath) {
    Get-Content -LiteralPath $metadataPath -Raw | ConvertFrom-Json
}
$alreadyInstalled = $metadata -and $currentHash -eq $metadata.PatchedHash
if (!$alreadyInstalled -and $currentHash -ne $supportedHash) {
    throw 'This Sonar DLL does not match the supported SteelSeries build. Check the README before proceeding.'
}

$archive = Join-Path $env:ProgramFiles 'SteelSeries\GG\resources\app.asar'
$archiveHash = (Get-FileHash -LiteralPath $archive).Hash
$preparedArchive = Join-Path $settings 'app.patched.asar'
$archiveMatches = $archiveHash -eq '4ACFFAF1380DECE537DBE09551EF7C32C21D4A7C5C7802C0AA14FB364C0F9AC1'
if (!$archiveMatches -and (!(Test-Path -LiteralPath $preparedArchive) -or (Get-FileHash -LiteralPath $preparedArchive).Hash -ne $archiveHash)) {
    throw 'The GG client archive does not match the supported build.'
}

$null = New-Item -Path $settings -ItemType Directory -Force
if (!$alreadyInstalled) {
    $backup = Join-Path $settings 'SoundStage.Services.original.dll'
    if (!(Test-Path -LiteralPath $backup)) { Copy-Item -LiteralPath $dll -Destination $backup }
    if ((Get-FileHash -LiteralPath $backup).Hash -ne $supportedHash) { throw 'The Sonar backup does not match the supported build.' }
    $stage = Join-Path $settings 'SoundStage.Services.patched.dll'
    $dnlib = (Get-Item -LiteralPath $DnlibPath).FullName
    & (Join-Path $source 'Build-Patch.ps1') -InputDll $backup -OutputDll $stage -SettingsDirectory $settings -DnlibPath $dnlib
    [ordered]@{
        Backup = $backup
        Original = $dll
        OriginalHash = $supportedHash
        PatchedHash = (Get-FileHash -LiteralPath $stage).Hash
    } | ConvertTo-Json | Set-Content -LiteralPath $metadataPath -Encoding utf8
}

if (!(Test-Path -LiteralPath (Join-Path $settings 'playback-output.txt'))) {
    [IO.File]::WriteAllText((Join-Path $settings 'playback-output.txt'), 'Media')
}
if (!(Test-Path -LiteralPath (Join-Path $settings 'volume-step.txt'))) {
    [IO.File]::WriteAllText((Join-Path $settings 'volume-step.txt'), '2')
}
foreach ($name in 'AudioBridge.cs','Install-GGOutputPatch.ps1','Sonar-Output-Settings.ps1') {
    Copy-Item -LiteralPath (Join-Path $source $name) -Destination $settings -Force
}

$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$windowExe = Join-Path $settings 'SonarOutputSettings.exe'
& $compiler /nologo /target:winexe /platform:x64 /optimize+ /r:System.Windows.Forms.dll /r:System.Drawing.dll "/out:$windowExe" (Join-Path $source 'SonarOutputSettings.cs')
if ($LASTEXITCODE) { throw 'The settings window did not compile. Close any open copy of the settings window and retry.' }

$state = & (Join-Path $settings 'Install-GGOutputPatch.ps1')
& (Join-Path $source 'Install-ClientPatch.ps1') -StateDirectory $settings
$entry = Join-Path ([Environment]::GetFolderPath('Programs')) 'Sonar Output Settings.lnk'
$shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut($entry)
$shortcut.TargetPath = $windowExe
$shortcut.WorkingDirectory = $settings
$shortcut.Description = 'Set the Windows playback output and Sonar Media shortcut step'
$shortcut.Save()
$state | Select-Object mode,areEndpointsConfigured
Write-Output 'Open Sonar Output Settings from Start.'
