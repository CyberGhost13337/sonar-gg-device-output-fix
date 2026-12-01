param(
    [Parameter(Mandatory)][string]$InputArchive,
    [Parameter(Mandatory)][string]$OutputArchive
)
$ErrorActionPreference = 'Stop'
$archive = [IO.File]::ReadAllBytes($InputArchive)
$headerSize = [BitConverter]::ToUInt32($archive, 4)
$indexLength = [BitConverter]::ToUInt32($archive, 12)
$dataStart = 8 + $headerSize
if ($indexLength -lt 2 -or $indexLength -gt $headerSize - 8 -or $dataStart -gt $archive.Length) {
    throw 'Unexpected Electron archive header.'
}
$utf8 = [Text.Encoding]::UTF8
$header = $utf8.GetString($archive, 16, $indexLength)
$index = $header | ConvertFrom-Json -AsHashtable -Depth 64
$original = 'e=>{const t=o(e).find((e=>e.role===a.Sr));return(null==t?void 0:t.defaultRole)===a.NF||(null==t?void 0:t.defaultRole)===a.nM}'
$replacement = 'e=>o(e).some(e=>/^(game|chatRender|media|aux)$/.test(e.role)&&e.dataFlow===a.xd&&[a.NF,a.nM].includes(e.defaultRole))'
$replacement = $replacement.PadRight($original.Length)
$matcher = [regex]::new([regex]::Escape($original))
$latin = [Text.Encoding]::Latin1
$found = @(
    function Find-Selector($files) {
        foreach ($entry in $files.GetEnumerator()) {
            $node = $entry.Value
            if ($node.files) {
                Find-Selector $node.files
            } elseif ($entry.Key.EndsWith('.js') -and $node.size -and !$node.unpacked) {
                $start = [int]($dataStart + [int64]$node.offset)
                $length = [int]$node.size
                $match = $matcher.Match($latin.GetString($archive, $start, $length))
                if ($match.Success) {
                    if ($match.NextMatch().Success) { throw 'The GG selector matched multiple times in one bundle.' }
                    [pscustomobject]@{ Node=$node; Start=$start; Length=$length; Position=$match.Index }
                }
            }
        }
    }
    Find-Selector $index.files
)
if ($found.Count -ne 1) { throw 'The installed GG archive does not contain the expected output selector.' }
$bundle = $found[0]
$record = $bundle.Node.integrity
if ($record -and ($record.algorithm -ne 'SHA256' -or !$record.blockSize -or !$record.blocks)) {
    throw 'Unexpected GG bundle integrity format.'
}

function Get-ArchiveHash([int]$offset, [int]$length) {
    $hash = [Security.Cryptography.SHA256]::Create()
    try { [Convert]::ToHexString($hash.ComputeHash($archive, $offset, $length)).ToLowerInvariant() }
    finally { $hash.Dispose() }
}
$beforeHash =  (Get-ArchiveHash ($bundle.Start) ($bundle.Length))
if ($record -and $record.hash -ne $beforeHash) { throw 'The original GG bundle hash did not validate.' }
$next = $utf8.GetBytes($replacement)
[Array]::Copy($next, 0, $archive, $bundle.Start + $bundle.Position, $next.Length)
if ($record) {
    $before = $record | ConvertTo-Json -Compress -Depth 8
    $record.hash =  (Get-ArchiveHash ($bundle.Start) ($bundle.Length))
    for ($offset = 0; $offset -lt $bundle.Length; $offset += $record.blockSize) {
        $blockIndex = [int][Math]::Floor($offset / $record.blockSize)
        $blockLength = [Math]::Min($record.blockSize, $bundle.Length - $offset)
        $record.blocks[$blockIndex] =  (Get-ArchiveHash ($bundle.Start + $offset) ($blockLength))
    }
    $after = $record | ConvertTo-Json -Compress -Depth 8
    $positions = [regex]::Matches($header, [regex]::Escape($before))
    if ($positions.Count -ne 1 -or $before.Length -ne $after.Length) { throw 'The GG integrity entry could not be updated in place.' }
    $header = $header.Replace($before, $after)
    $updatedIndex = $utf8.GetBytes($header)
    if ($updatedIndex.Length -ne $indexLength) { throw 'The GG archive header changed size.' }
    [Array]::Copy($updatedIndex, 0, $archive, 16, $updatedIndex.Length)
}
[IO.File]::WriteAllBytes($OutputArchive, $archive)
