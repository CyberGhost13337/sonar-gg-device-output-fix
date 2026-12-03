param(
    [Parameter(Mandatory)][string]$StateDirectory,
    [switch]$Restore,
    [switch]$Check
)
$ErrorActionPreference = 'Stop'
$gg = Join-Path $env:ProgramFiles 'SteelSeries\GG'
$target = Join-Path $gg 'resources\app.asar'
$client = Join-Path $gg 'SteelSeriesGGClient.exe'
$version = (Get-Item -LiteralPath (Join-Path $gg 'SteelSeriesGG.exe')).VersionInfo.ProductVersion
$builds = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'supported-builds.json') -Raw | ConvertFrom-Json -AsHashtable
$build = $builds[$version]
if (!$build) { throw "SteelSeries GG $version is not supported." }
$stockHash = $build.clientArchiveSha256
$backup = Join-Path $StateDirectory "app.original-$version.asar"
$patched = Join-Path $StateDirectory "app.patched-$version.asar"
$legacyBackup = Join-Path $StateDirectory 'app.original.asar'
if (!(Test-Path -LiteralPath $backup) -and (Test-Path -LiteralPath $legacyBackup) -and
    (Get-FileHash -LiteralPath $legacyBackup).Hash -eq $stockHash) {
    $backup = $legacyBackup
    $patched = Join-Path $StateDirectory 'app.patched.asar'
}

$current = (Get-FileHash -LiteralPath $target).Hash
if ($current -eq $stockHash) {
    if ($Restore) { return }
    if ((Test-Path -LiteralPath $backup) -and (Get-FileHash -LiteralPath $backup).Hash -ne $stockHash) {
        throw 'The GG client backup does not match this build.'
    }
    if ($Check) { return }
    if (!(Test-Path -LiteralPath $backup)) { Copy-Item -LiteralPath $target -Destination $backup }
    & (Join-Path $PSScriptRoot 'Build-ClientPatch.ps1') -InputArchive $backup -OutputArchive $patched
    $changedHash = (Get-FileHash -LiteralPath $patched).Hash
} else {
    if (!(Test-Path -LiteralPath $backup) -or (Get-FileHash -LiteralPath $backup).Hash -ne $stockHash -or
        !(Test-Path -LiteralPath $patched) -or (Get-FileHash -LiteralPath $patched).Hash -ne $current) {
        throw 'The installed mixer archive does not match the current GG build. Repair the GG installation first.'
    }
    if (!$Restore) { return }
    $changedHash = $current
}

function Set-ClientArchive([string]$source, [string]$expected, [string]$wanted) {
    $script = @'
$ErrorActionPreference = 'Stop'
$target = Join-Path $env:ProgramFiles 'SteelSeries\GG\resources\app.asar'
$client = Join-Path $env:ProgramFiles 'SteelSeries\GG\SteelSeriesGGClient.exe'
$source = [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String('ARCHIVE_SOURCE'))
$temp = Join-Path (Split-Path $target) ('app.' + [Guid]::NewGuid().ToString('N') + '.tmp')
try {
    if ((Get-FileHash -LiteralPath $target).Hash -ne 'CURRENT_HASH') { exit 11 }
    $bytes = [IO.File]::ReadAllBytes($source)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $hash = [BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-', '') } finally { $sha.Dispose() }
    if ($hash -ne 'NEXT_HASH') { exit 12 }
    [IO.File]::WriteAllBytes($temp, $bytes)
    [IO.File]::SetLastWriteTimeUtc($temp,[IO.File]::GetLastWriteTimeUtc($target))
    for ($attempt = 0; $attempt -lt 4; $attempt++) {
        $clients = Get-Process -Name SteelSeriesGGClient -ErrorAction SilentlyContinue | Where-Object Path -eq $client
        foreach ($process in $clients) {
            Stop-Process -Id $process.Id -ErrorAction SilentlyContinue
            try { [void]$process.WaitForExit(2000) } catch [InvalidOperationException] {}
        }
        if ((Get-FileHash -LiteralPath $target).Hash -ne 'CURRENT_HASH') { exit 11 }
        try {
            [IO.File]::Replace($temp, $target, [NullString]::Value)
            exit 0
        } catch [IO.IOException] {
            if ($attempt -eq 3) { exit 13 }
            Start-Sleep -Milliseconds 250
        }
    }
} catch {
    exit 14
} finally {
    [IO.File]::Delete($temp)
}
'@
    $encodedPath = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($source))
    $script = $script.Replace('ARCHIVE_SOURCE',$encodedPath).Replace('CURRENT_HASH',$expected).Replace('NEXT_HASH',$wanted)
    $command = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($script))
    $shell = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]::new($identity)
    $launch = @{
        FilePath=$shell; WindowStyle='Hidden'; WorkingDirectory=$env:WINDIR
        ArgumentList='-NoProfile','-NonInteractive','-EncodedCommand',$command
        Wait=$true; PassThru=$true
    }
    if (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        $launch.Verb = 'RunAs'
    }
    $worker = Start-Process @launch
    if ($worker.ExitCode -ne 0) { throw "GG client replacement failed with status $($worker.ExitCode)." }
}

function Start-Client {
    $clientProcesses = @(Get-Process -Name SteelSeriesGGClient -ErrorAction SilentlyContinue | Where-Object Path -eq $client)
    if (!$clientProcesses) {
        $props = Join-Path $env:ProgramData 'SteelSeries\GG\coreProps.json'
        Start-Process -FilePath $client -WorkingDirectory $gg -ArgumentList ('"' + $props + '" ""') -WindowStyle Hidden
    }
    $deadline = [DateTime]::UtcNow.AddSeconds(22)
    do {
        $window = Get-Process -Name SteelSeriesGGClient -ErrorAction SilentlyContinue |
            Where-Object { $_.Path -eq $client -and $_.MainWindowTitle -eq 'SteelSeries GG' } |
            Select-Object -First 1
        if ($window) { return $window }
        Start-Sleep -Milliseconds 350
    } while ([DateTime]::UtcNow -lt $deadline)
    throw 'The SteelSeries GG window did not open.'
}

$source = if ($Restore) { $backup } else { $patched }
$next = if ($Restore) { $stockHash } else { $changedHash }
try {
    Set-ClientArchive $source $current $next
    $null = Start-Client
} catch {
    $failure = $_
    if (!$Restore -and (Get-FileHash -LiteralPath $target).Hash -eq $changedHash) {
        Write-Warning 'Restoring the original GG client archive.'
        Set-ClientArchive $backup $changedHash $stockHash
    }
    try { $null = Start-Client } catch { Write-Warning $_.Exception.Message }
    throw $failure
}
