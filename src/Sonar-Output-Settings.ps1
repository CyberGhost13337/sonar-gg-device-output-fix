param([Parameter(Mandatory)][ValidateSet('Media','Gaming','Chat','Aux')][string]$Apply, [ValidateRange(1,20)][int]$Step = 2)
$ErrorActionPreference = 'Stop'
$preferenceFile = Join-Path $PSScriptRoot 'playback-output.txt'
$stepFile = Join-Path $PSScriptRoot 'volume-step.txt'
Add-Type -Path (Join-Path $PSScriptRoot 'AudioBridge.cs')
$outputRoles = @{ Media = 'media'; Gaming = 'game'; Chat = 'chatRender'; Aux = 'aux' }
$choice = @($outputRoles.Keys | Where-Object { $_ -eq $Apply })[0]

function Read-Setting([string]$path) {
    if ([IO.File]::Exists($path)) { [IO.File]::ReadAllText($path) }
}

function Write-Setting([string]$path, $value) {
    if ($null -eq $value) {
        [IO.File]::Delete($path)
        return
    }
    $stagedPath = "$path.$([Guid]::NewGuid().ToString('N')).tmp"
    try {
        [IO.File]::WriteAllText($stagedPath, [string]$value)
        [IO.File]::Move($stagedPath, $path, $true)
    } finally {
        [IO.File]::Delete($stagedPath)
    }
}

$address = [SonarOutputSettings.SonarApi]::Discover()
$devices = Invoke-RestMethod -Uri "$address/audioDevices?onlySteelSeriesVAD=true" -TimeoutSec 3
$target = $devices | Where-Object { $_.dataFlow -eq 'render' -and $_.state -eq 'active' -and $_.role -eq $outputRoles[$choice] } | Select-Object -First 1
if (!$target.id) { throw "Sonar $choice is unavailable. Enable that output in Sonar and try again." }

$previousChoice = Read-Setting $preferenceFile
$previousStep = Read-Setting $stepFile
$previousDefault = [SonarOutputSettings.WindowsPlaybackDefault]::Get(1)

try {
    Write-Setting $preferenceFile $choice
    Write-Setting $stepFile $Step.ToString([Globalization.CultureInfo]::InvariantCulture)
    if ($previousDefault -ne $target.id) { [SonarOutputSettings.WindowsPlaybackDefault]::SetMultimedia([string]$target.id) }
    if ([SonarOutputSettings.WindowsPlaybackDefault]::Get(1) -ne $target.id) { throw 'Windows did not switch to the selected output.' }
} catch {
    Write-Setting $preferenceFile $previousChoice
    Write-Setting $stepFile $previousStep
    if ([SonarOutputSettings.WindowsPlaybackDefault]::Get(1) -ne $previousDefault) { [SonarOutputSettings.WindowsPlaybackDefault]::SetMultimedia($previousDefault) }
    throw
}

[pscustomobject]@{ PlaybackOutput = $choice; VolumeShortcutStep = $Step }
