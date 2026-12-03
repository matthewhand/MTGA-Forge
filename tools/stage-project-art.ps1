# Fetch a project-owned PNG into a private Forge profile before starting the game.
param(
    [Parameter(Mandatory=$true)][string]$Data,
    [ValidatePattern('^[A-Za-z0-9_-]+[.]png$')][string]$AssetName,
    [ValidatePattern('^[0-9A-Fa-f]{64}$')][string]$ExpectedSha256,
    [ValidateSet('forge-discord', 'draft-star-trek', 'draft-vintage-cube', 'featured-event')][string]$Tile = 'featured-event'
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\project-origin.ps1"
$dataRoot = (Resolve-Path -LiteralPath $Data).ProviderPath
if (-not (Test-Path -LiteralPath $dataRoot -PathType Container)) { throw 'Choose a Forge data directory.' }
$branding = Get-ForgeProjectBranding (Split-Path $PSScriptRoot -Parent) $dataRoot
if (-not $branding.TileAssetBaseUrl) { throw 'Set a project tile asset base first.' }
$Tile = $Tile.ToLowerInvariant()
if (-not $AssetName) { $AssetName = "$Tile.png" }
$uri = [Uri]($branding.TileAssetBaseUrl + '/' + $AssetName)
$request = [Net.HttpWebRequest]::CreateHttp($uri)
$request.AllowAutoRedirect = $false
$request.UseDefaultCredentials = $false
$request.Timeout = 12000
$request.ReadWriteTimeout = 12000
$max = 1MB
$response = $request.GetResponse()
try {
    if ([int]$response.StatusCode -ne 200 -or $response.ContentLength -gt $max) {
        throw 'The tile must be a direct HTTPS response of no more than 1 MiB.'
    }
    $stream = $response.GetResponseStream()
    $buffer = New-Object byte[] 32768
    $dataBytes = New-Object IO.MemoryStream
    try {
        while (($n = $stream.Read($buffer, 0, $buffer.Length)) -gt 0) {
            if ($dataBytes.Length + $n -gt $max) { throw 'Tile exceeds 1 MiB.' }
            $dataBytes.Write($buffer, 0, $n)
        }
        $bytes = $dataBytes.ToArray()
    } finally {
        $dataBytes.Dispose()
        $stream.Dispose()
    }
} finally {
    $response.Dispose()
}
$prefix = '137,80,78,71,13,10,26,10,0,0,0,13,73,72,68,82'
$iend = '0,0,0,0,73,69,78,68,174,66,96,130'
if ($bytes.Length -lt 45 -or ($bytes[0..15] -join ',') -ne $prefix -or
    ($bytes[($bytes.Length - 12)..($bytes.Length - 1)] -join ',') -ne $iend) {
    throw 'Expected a complete PNG image.'
}
foreach ($at in 16,20) {
    $dimension = [long]0
    foreach ($i in $at..($at + 3)) { $dimension = $dimension * 256 + $bytes[$i] }
    if ($dimension -lt 1 -or $dimension -gt 2048) { throw 'PNG dimensions must be within 2048 pixels.' }
}
# Check all chunk checksums. Windows image decoders may accept damaged pixel data.
function Read-PngWord([byte[]]$ImageBytes, [int]$Offset) {
    16777216L * $ImageBytes[$Offset] + 65536L * $ImageBytes[$Offset+1] + 256L * $ImageBytes[$Offset+2] + $ImageBytes[$Offset+3]
}
$crcTable = New-Object uint32[] 256
$polynomial = [uint32]3988292384
for ($entry = 0; $entry -lt $crcTable.Length; $entry++) {
    $value = [uint32]$entry
    for ($bit = 0; $bit -lt 8; $bit++) {
        if ($value -band 1) { $value = ($value -shr 1) -bxor $polynomial }
        else { $value = $value -shr 1 }
    }
    $crcTable[$entry] = $value
}
for ($offset = 8; $offset -lt $bytes.Length; $offset = $end + 4) {
    if ($bytes.Length - $offset -lt 12) { throw 'Truncated PNG chunk.' }
    $length = Read-PngWord $bytes $offset
    if ($length -gt ($bytes.Length - $offset - 12)) { throw 'Truncated PNG chunk data.' }
    $end = $offset + 8 + [int]$length
    $crc = [uint32]::MaxValue
    for ($cursor = $offset + 4; $cursor -lt $end; $cursor++) {
        $crc = $crcTable[($crc -bxor $bytes[$cursor]) -band 255] -bxor ($crc -shr 8)
    }
    if (($crc -bxor [uint32]::MaxValue) -ne (Read-PngWord $bytes $end)) { throw 'PNG chunk checksum failed.' }
}
# Decode before replacing the last good override. Header and byte bounds were checked above.
Add-Type -AssemblyName System.Drawing
$encoded = [IO.MemoryStream]::new($bytes, $false)
try {
    $image = [Drawing.Image]::FromStream($encoded, $false, $true)
    try {
        $decoded = [Drawing.Bitmap]::new($image)
        $decoded.Dispose()
    } finally { $image.Dispose() }
} finally { $encoded.Dispose() }
$sha = [Security.Cryptography.SHA256]::Create()
try { $hash = ([BitConverter]::ToString($sha.ComputeHash($bytes))).Replace('-', '').ToLowerInvariant() }
finally { $sha.Dispose() }
if ($ExpectedSha256 -and $hash -ne $ExpectedSha256) { throw 'PNG SHA-256 differs from the expected asset.' }
$directory = Join-Path $dataRoot 'art'
$target = Join-Path $directory "$Tile.png"
if (-not (Test-Path -LiteralPath $directory)) { New-Item -ItemType Directory -Path $directory | Out-Null }
foreach ($path in $directory, $target) {
    if ((Test-Path -LiteralPath $path) -and ((Get-Item -LiteralPath $path).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'The tile path must not be redirected.'
    }
}
$temp = Join-Path $directory ('tile-' + [Guid]::NewGuid().ToString('N') + '.tmp')
try {
    [IO.File]::WriteAllBytes($temp, $bytes)
    if (Test-Path -LiteralPath $target) { [IO.File]::Replace($temp, $target, [NullString]::Value) }
    else { [IO.File]::Move($temp, $target) }
} finally {
    if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp }
}
"Project tile staged: $($bytes.Length) bytes, SHA-256 $hash"
