param([string]$SettingsDirectory = (Join-Path $env:LOCALAPPDATA 'SonarOutputSettings'))
$ErrorActionPreference = 'Stop'
$settings = [IO.Path]::GetFullPath($SettingsDirectory)
$deployer = Join-Path $settings 'Install-GGOutputPatch.ps1'
if (!(Test-Path -LiteralPath $deployer)) { throw 'The Sonar patch is not installed for this Windows user.' }
$failures = @()
try {
    $state = & $deployer -Restore
    $state | Select-Object mode,areEndpointsConfigured
} catch { $failures += $_.Exception.Message }
try { & (Join-Path $PSScriptRoot 'src\Install-ClientPatch.ps1') -StateDirectory $settings -Restore }
catch { $failures += $_.Exception.Message }
if ($failures.Count) { throw ($failures -join [Environment]::NewLine) }
